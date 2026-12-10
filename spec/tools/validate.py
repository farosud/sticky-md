#!/usr/bin/env python3
"""Validate the sticky.md spec: schemas, README samples and fixtures.

Usage (from the repo root):
    python3 -m venv .venv
    .venv/bin/pip install -q -r spec/tools/requirements.txt
    .venv/bin/python spec/tools/validate.py

What it checks
  1. The three JSON Schemas in spec/schema/ are valid JSON Schema 2020-12, every local $ref resolves, and
     mcp-tools.schema.json defines input, result and output schemas for exactly the 11 tools.
  2. Every fenced YAML block in spec/README.md is tagged with a `<!-- validate: KIND -->` comment and
     matches the schema for that kind. Tagged markdown/json/text blocks are checked too.
  3. Every file in spec/fixtures/valid/ passes.
  4. Every file in spec/fixtures/invalid/ fails, and fails only at the field named in its
     `# invalid (FIELD): reason` comment.

YAML is loaded with PyYAML's SafeLoader (YAML 1.1) on purpose: an unquoted timestamp becomes a datetime,
an unquoted #hex color becomes null and an unquoted 0.2 becomes a float, so they fail the schemas the same
way they would break a real app.

Exit code 0 only if everything above holds.
"""

from __future__ import annotations

import datetime
import json
import re
import sys
from dataclasses import dataclass
from pathlib import Path

import yaml
from jsonschema import Draft202012Validator
from jsonschema.exceptions import best_match

SPEC_DIR = Path(__file__).resolve().parent.parent
SCHEMA_DIR = SPEC_DIR / "schema"
README = SPEC_DIR / "README.md"
VALID_DIR = SPEC_DIR / "fixtures" / "valid"
INVALID_DIR = SPEC_DIR / "fixtures" / "invalid"

TOOLS = [
    "list_notes",
    "read_note",
    "create_note",
    "update_note",
    "move_note",
    "delete_note",
    "restore_note",
    "search_notes",
    "set_reminder",
    "run_note_action",
    "complete_action",
]

MIN_VALID_NOTES = 6
MIN_VALID_CONFIGS = 2
MIN_INVALID = 6

TIMESTAMP_RE = re.compile(r"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$")
NAME_RE = re.compile(r"^[a-z0-9][a-z0-9-]*$")
ACTION_ID_RE = re.compile(r"^[A-Za-z0-9_-]{1,64}$")
FENCE_RE = re.compile(r"^ {0,3}(`{3,}|~{3,})(.*)$")
RESULT_OPEN_RE = re.compile(r"^<!-- ai:result(?:[ \t]+(.*?))?[ \t]*-->$")
RESULT_CLOSE = "<!-- /ai:result -->"
ATTR_RE = re.compile(r'[ \t]*([a-z][a-z0-9_]*)=(?:"((?:[^"\\]|\\.)*)"|([^\s"]+))')
README_TAG_RE = re.compile(r"^<!-- validate: ([a-z-]+) -->$")
INVALID_TAG_RE = re.compile(r"^# invalid \(([^)]+)\): (.+)$", re.MULTILINE)


@dataclass(frozen=True)
class Problem:
    """One reason a document is not valid: where (a slash-separated field path) and why."""

    where: str
    why: str

    def __str__(self) -> str:
        return f"{self.where}: {self.why}" if self.where else self.why


# --------------------------------------------------------------------------------------------------------
# YAML and schema helpers
# --------------------------------------------------------------------------------------------------------


class UniqueKeyLoader(yaml.SafeLoader):
    """SafeLoader that refuses duplicate keys instead of silently keeping the last one."""

    def construct_mapping(self, node, deep=False):
        seen = set()
        for key_node, _ in node.value:
            key = self.construct_object(key_node, deep=deep)
            if key in seen:
                raise yaml.constructor.ConstructorError(
                    None, None, f"duplicate key {key!r}", key_node.start_mark
                )
            seen.add(key)
        return super().construct_mapping(node, deep=deep)


def load_yaml(text: str):
    """Safe-load one YAML document. Raises yaml.YAMLError."""
    return yaml.load(text, Loader=UniqueKeyLoader)


def load_schema(name: str) -> dict:
    return json.loads((SCHEMA_DIR / name).read_text(encoding="utf-8"))


def type_hint(instance) -> str | None:
    """Explain the usual YAML reason a value is not a string."""
    if isinstance(instance, (datetime.datetime, datetime.date)):
        return "unquoted timestamp: YAML read it as a date object and lost the original text; use double quotes"
    if instance is None:
        return "value is null: an unquoted # starts a YAML comment, so nothing is left; use double quotes"
    if isinstance(instance, bool):
        return "unquoted value was read as a boolean, not a string; use double quotes"
    if isinstance(instance, (int, float)):
        return "unquoted value was read as a number, not a string; use double quotes"
    return None


def schema_problems(validator: Draft202012Validator, instance) -> list[Problem]:
    """Run a validator and turn its errors into Problems with a field path."""
    problems = []
    for error in sorted(validator.iter_errors(instance), key=lambda e: list(map(str, e.absolute_path))):
        if error.validator in ("anyOf", "oneOf") and error.context:
            error = best_match([error])
        where = "/".join(str(part) for part in error.absolute_path)
        why = error.message
        if where.endswith(("_ref", "_env")) and error.validator == "pattern":
            why = "does not have the required form (value not shown, in case it is a secret)"
        if "propertyNames" in error.absolute_schema_path:
            where = f"{where}/{error.instance}".lstrip("/")
            why = "this field name is refused: secrets never live in files (use a keychain: reference)"
        elif error.validator in ("required", "dependentRequired"):
            wanted = error.validator_value
            if isinstance(wanted, dict):
                wanted = [k for present, deps in wanted.items() if present in error.instance for k in deps]
            missing = [key for key in wanted if key not in error.instance]
            if len(missing) == 1:
                where = f"{where}/{missing[0]}".lstrip("/")
                why = "required field is missing"
        elif error.validator == "type" and error.validator_value == "string":
            why = type_hint(error.instance) or why
        problems.append(Problem(where, why))
    return problems


def unresolved_refs(schema: dict) -> list[str]:
    """Return every local $ref in the schema that points at nothing."""
    missing = []

    def resolve(pointer: str) -> bool:
        node = schema
        for part in pointer.lstrip("#/").split("/"):
            part = part.replace("~1", "/").replace("~0", "~")
            if not isinstance(node, dict) or part not in node:
                return False
            node = node[part]
        return True

    def walk(node):
        if isinstance(node, dict):
            ref = node.get("$ref")
            if isinstance(ref, str) and (not ref.startswith("#/") or not resolve(ref)):
                missing.append(ref)
            for value in node.values():
                walk(value)
        elif isinstance(node, list):
            for value in node:
                walk(value)

    walk(schema)
    return missing


# --------------------------------------------------------------------------------------------------------
# Notes
# --------------------------------------------------------------------------------------------------------


def split_note(text: str) -> tuple[str | None, str]:
    """Split a note into (front matter text or None, body). Raises ValueError if it is not closed."""
    lines = text.splitlines(keepends=True)
    if not lines or lines[0].rstrip("\r\n") != "---":
        return None, text
    for index in range(1, len(lines)):
        if lines[index].rstrip("\r\n") == "---":
            return "".join(lines[1:index]), "".join(lines[index + 1 :])
    raise ValueError("front matter starts with --- but has no closing --- line")


def parse_marker_attributes(raw: str) -> tuple[dict[str, str], list[Problem]]:
    """Parse the `key=value ...` part of a result marker."""
    attributes: dict[str, str] = {}
    problems = []
    position = 0
    while position < len(raw):
        match = ATTR_RE.match(raw, position)
        if not match:
            problems.append(Problem("result/marker", f"cannot parse marker attributes at: {raw[position:]!r}"))
            break
        key = match.group(1)
        value = match.group(3)
        if value is None:
            value = re.sub(r"\\(.)", r"\1", match.group(2))
        if key in attributes:
            problems.append(Problem(f"result/{key}", "key appears twice in the marker"))
        attributes[key] = value
        position = match.end()
        if position < len(raw) and raw[position] not in " \t":
            problems.append(Problem("result/marker", "attributes must be separated by spaces"))
            break
    return attributes, problems


def marker_problems(attributes: dict[str, str]) -> list[Problem]:
    """Check the keys of one result marker against the spec grammar."""
    problems = []
    action_id = attributes.get("id")
    if action_id is None:
        problems.append(Problem("result/id", "required key is missing"))
    elif not ACTION_ID_RE.match(action_id):
        problems.append(Problem("result/id", f"{action_id!r} is not a valid action id"))
    status = attributes.get("status")
    if status is None:
        problems.append(Problem("result/status", "required key is missing"))
    elif status not in ("pending", "done", "failed"):
        problems.append(Problem("result/status", f"{status!r} is not one of pending, done, failed"))
    has_agent, has_provider = "agent" in attributes, "provider" in attributes
    if has_agent == has_provider:
        problems.append(Problem("result/agent", "exactly one of agent or provider is required"))
    for key in ("agent", "provider"):
        if key in attributes and not NAME_RE.match(attributes[key]):
            problems.append(Problem(f"result/{key}", f"{attributes[key]!r} is not a valid name"))
    at = attributes.get("at")
    if at is None:
        problems.append(Problem("result/at", "required key is missing"))
    elif not TIMESTAMP_RE.match(at):
        problems.append(Problem("result/at", f"{at!r} is not ISO 8601 with T and an offset"))
    if "model" in attributes and not attributes["model"]:
        problems.append(Problem("result/model", "must not be empty"))
    if "error" in attributes and status != "failed":
        problems.append(Problem("result/error", "error is only allowed with status=failed"))
    return problems


def body_problems(body: str) -> list[Problem]:
    """Check every result block in a note body (blocks inside fenced code are ignored)."""
    problems = []
    seen_ids = set()
    fence = None
    lines = [line.rstrip("\r") for line in body.split("\n")]
    index = 0
    while index < len(lines):
        line = lines[index]
        fence_match = FENCE_RE.match(line)
        if fence is not None:
            if fence_match and fence_match.group(1)[0] == fence[0] and len(fence_match.group(1)) >= len(fence):
                if not fence_match.group(2).strip():
                    fence = None
            index += 1
            continue
        if fence_match:
            fence = fence_match.group(1)
            index += 1
            continue
        open_match = RESULT_OPEN_RE.match(line)
        if not open_match:
            index += 1
            continue
        raw = open_match.group(1) or ""
        if "-->" in raw:
            problems.append(Problem("result/marker", "a marker value must not contain -->"))
        attributes, parse_problems = parse_marker_attributes(raw)
        problems.extend(parse_problems)
        if not parse_problems:
            problems.extend(marker_problems(attributes))
        action_id = attributes.get("id")
        if action_id is not None:
            if action_id in seen_ids:
                problems.append(Problem("result/id", f"action id {action_id!r} is used twice in this note"))
            seen_ids.add(action_id)
        end = index + 1
        while end < len(lines) and lines[end] != RESULT_CLOSE:
            end += 1
        if end == len(lines):
            problems.append(Problem("result/close", "result block has no closing <!-- /ai:result --> line"))
            break
        for content in lines[index + 1 : end]:
            if "-->" in content:
                problems.append(Problem("result/content", "--> inside a result must be written as --&gt;"))
                break
        index = end + 1
    return problems


def note_problems(text: str, validator: Draft202012Validator) -> list[Problem]:
    """All problems of one note file: front matter YAML, schema and result blocks."""
    try:
        front_matter_text, body = split_note(text)
    except ValueError as error:
        return [Problem("", str(error))]
    problems = []
    if front_matter_text is not None:
        problems.extend(yaml_problems(front_matter_text, validator))
    problems.extend(body_problems(body))
    return problems


def yaml_problems(text: str, validator: Draft202012Validator) -> list[Problem]:
    """Problems of one YAML mapping (front matter or config) against a schema."""
    try:
        data = load_yaml(text)
    except yaml.YAMLError as error:
        return [Problem("", "YAML does not parse: " + " ".join(str(error).split()))]
    if data is None:
        data = {}
    if not isinstance(data, dict):
        return [Problem("", f"expected a YAML mapping, got {type(data).__name__}")]
    return schema_problems(validator, data)


# --------------------------------------------------------------------------------------------------------
# README blocks
# --------------------------------------------------------------------------------------------------------


@dataclass(frozen=True)
class Block:
    """One fenced code block of a Markdown file."""

    line: int
    language: str
    kind: str | None
    text: str


def fenced_blocks(markdown: str) -> list[Block]:
    """Extract fenced code blocks; `kind` is the `<!-- validate: KIND -->` tag right above, if any."""
    blocks = []
    lines = markdown.split("\n")
    index = 0
    tag = None
    while index < len(lines):
        line = lines[index]
        tag_match = README_TAG_RE.match(line.strip())
        if tag_match:
            tag = tag_match.group(1)
            index += 1
            continue
        fence_match = FENCE_RE.match(line)
        if not fence_match:
            if line.strip():
                tag = None
            index += 1
            continue
        fence = fence_match.group(1)
        language = fence_match.group(2).strip().split(" ")[0]
        start = index + 1
        end = start
        while end < len(lines):
            close = FENCE_RE.match(lines[end])
            if close and close.group(1)[0] == fence[0] and len(close.group(1)) >= len(fence):
                if not close.group(2).strip():
                    break
            end += 1
        blocks.append(Block(index + 1, language, tag, "\n".join(lines[start:end]) + "\n"))
        tag = None
        index = end + 1
    return blocks


# --------------------------------------------------------------------------------------------------------
# Report
# --------------------------------------------------------------------------------------------------------


class Report:
    """Collects check results and prints them as they happen."""

    def __init__(self) -> None:
        self.checks = 0
        self.failures = 0

    def section(self, title: str) -> None:
        print(f"\n{title}")

    def ok(self, label: str, *details: str) -> None:
        self.checks += 1
        print(f"  ok    {label}")
        for detail in details:
            print(f"        {detail}")

    def fail(self, label: str, *details: str) -> None:
        self.checks += 1
        self.failures += 1
        print(f"  FAIL  {label}")
        for detail in details:
            print(f"        {detail}")

    def expect_valid(self, label: str, problems: list[Problem]) -> None:
        if problems:
            self.fail(label, *(str(problem) for problem in problems))
        else:
            self.ok(label)


def check_schemas(report: Report) -> dict[str, dict]:
    report.section("schemas (spec/schema)")
    schemas = {}
    for name in ("note-front-matter", "folder-config", "mcp-tools"):
        file_name = f"{name}.schema.json"
        try:
            schema = load_schema(file_name)
            Draft202012Validator.check_schema(schema)
        except Exception as error:  # noqa: BLE001 - any failure here is a broken schema file
            report.fail(file_name, " ".join(str(error).split())[:300])
            continue
        missing = unresolved_refs(schema)
        if missing:
            report.fail(file_name, *(f"unresolved $ref {ref}" for ref in missing))
            continue
        schemas[name] = schema
        report.ok(f"{file_name} is valid JSON Schema 2020-12, all $refs resolve")
    tools_schema = schemas.get("mcp-tools")
    if tools_schema:
        listed = list(tools_schema.get("properties", {}))
        defs = tools_schema.get("$defs", {})
        gaps = [f"{tool}_{part}" for tool in TOOLS for part in ("input", "result", "output") if f"{tool}_{part}" not in defs]
        if listed != TOOLS:
            report.fail("mcp-tools lists the 11 tools", f"expected {TOOLS}", f"found    {listed}")
        elif gaps:
            report.fail("mcp-tools has input, result and output for each tool", "missing: " + ", ".join(gaps))
        else:
            report.ok(f"mcp-tools defines input, result and output for {len(TOOLS)} tools")
    return schemas


def tool_validator(tools_schema: dict, definition: str) -> Draft202012Validator:
    """A validator for one definition inside mcp-tools.schema.json."""
    return Draft202012Validator({"$ref": f"#/$defs/{definition}", "$defs": tools_schema["$defs"]})


def check_readme(report: Report, validators: dict[str, Draft202012Validator], tools_schema: dict) -> None:
    report.section("samples in spec/README.md")
    blocks = fenced_blocks(README.read_text(encoding="utf-8"))
    checked = 0
    for block in blocks:
        label = f"line {block.line}: {block.language or 'text'} block"
        if block.kind is None:
            if block.language in ("yaml", "yml"):
                report.fail(label, "YAML block has no <!-- validate: KIND --> tag above it")
            continue
        checked += 1
        label += f" as {block.kind}"
        if block.kind == "note":
            report.expect_valid(label, note_problems(block.text, validators["note-front-matter"]))
        elif block.kind == "note-front-matter":
            report.expect_valid(label, yaml_problems(block.text, validators["note-front-matter"]))
        elif block.kind == "folder-config":
            report.expect_valid(label, yaml_problems(block.text, validators["folder-config"]))
        elif block.kind == "note-body":
            report.expect_valid(label, body_problems(block.text))
        elif block.kind == "webhook-payload":
            try:
                payload = json.loads(block.text)
            except json.JSONDecodeError as error:
                report.fail(label, f"JSON does not parse: {error}")
                continue
            report.expect_valid(label, schema_problems(tool_validator(tools_schema, "webhook_payload"), payload))
        else:
            report.fail(label, f"unknown validate kind {block.kind!r}")
    if checked == 0:
        report.fail("README has tagged sample blocks", "found none; the extractor or the tags are broken")


def check_examples(report: Report, path: Path, tools_schema: dict, expect_valid: bool) -> None:
    """Check a list of {tool, input?, output?, why?} MCP examples."""
    examples = json.loads(path.read_text(encoding="utf-8"))
    seen = set()
    for number, example in enumerate(examples, start=1):
        tool = example.get("tool")
        if tool not in TOOLS:
            report.fail(f"{path.name} #{number}", f"unknown tool {tool!r}")
            continue
        for part in ("input", "output"):
            if part not in example:
                continue
            seen.add((tool, part))
            label = f"{path.name} #{number}: {tool} {part}"
            value = example[part]
            problems = schema_problems(tool_validator(tools_schema, f"{tool}_{part}"), value)
            if problems and part == "output":
                # Say why the branch the example is aiming at (an error or a result) does not match.
                branch = "error_result" if isinstance(value, dict) and "error" in value else f"{tool}_result"
                problems = schema_problems(tool_validator(tools_schema, branch), value) or problems
            if expect_valid:
                report.expect_valid(label, problems)
            elif problems:
                report.ok(f"{label} is rejected", f"stated: {example.get('why', '(no reason given)')}", f"found:  {problems[0]}")
            else:
                report.fail(label, "expected this example to be rejected, but it passed", f"stated: {example.get('why')}")
    if expect_valid:
        missing = [f"{tool} {part}" for tool in TOOLS for part in ("input", "output") if (tool, part) not in seen]
        if missing:
            report.fail(f"{path.name} has an example for every tool", "missing: " + ", ".join(missing))


def fixture_problems(path: Path, validators: dict[str, Draft202012Validator]) -> list[Problem]:
    text = path.read_text(encoding="utf-8")
    if path.suffix == ".md":
        return note_problems(text, validators["note-front-matter"])
    return yaml_problems(text, validators["folder-config"])


def check_valid_fixtures(report: Report, validators: dict[str, Draft202012Validator], tools_schema: dict) -> None:
    report.section("valid fixtures (spec/fixtures/valid): each must pass")
    notes = sorted(VALID_DIR.rglob("*.md"))
    configs = sorted(VALID_DIR.rglob("*.yml"))
    ids: dict[str, Path] = {}
    for path in notes + configs:
        problems = fixture_problems(path, validators)
        if path.suffix == ".md":
            front_matter_text, _ = split_note(path.read_text(encoding="utf-8")) if not problems else (None, "")
            note_id = (load_yaml(front_matter_text) or {}).get("id") if front_matter_text else None
            if note_id is not None:
                if note_id in ids:
                    problems.append(Problem("id", f"same id as {ids[note_id].name}; ids are unique per folder"))
                ids[note_id] = path
        report.expect_valid(str(path.relative_to(VALID_DIR)), problems)
    examples = VALID_DIR / "mcp-examples.json"
    if examples.exists():
        check_examples(report, examples, tools_schema, expect_valid=True)
    else:
        report.fail("mcp-examples.json", "file is missing")
    if len(notes) < MIN_VALID_NOTES or len(configs) < MIN_VALID_CONFIGS:
        report.fail(
            "enough valid fixtures",
            f"found {len(notes)} notes (need {MIN_VALID_NOTES}) and {len(configs)} configs (need {MIN_VALID_CONFIGS})",
        )


def check_invalid_fixtures(report: Report, validators: dict[str, Draft202012Validator], tools_schema: dict) -> None:
    report.section("invalid fixtures (spec/fixtures/invalid): each must fail for its stated reason")
    paths = sorted(list(INVALID_DIR.rglob("*.md")) + list(INVALID_DIR.rglob("*.yml")))
    for path in paths:
        label = str(path.relative_to(INVALID_DIR))
        tag = INVALID_TAG_RE.search(path.read_text(encoding="utf-8"))
        if not tag:
            report.fail(label, "no `# invalid (FIELD): reason` comment line")
            continue
        field, reason = tag.group(1), tag.group(2)
        problems = fixture_problems(path, validators)
        elsewhere = [p for p in problems if p.where != field and not p.where.startswith(field + "/")]
        if not problems:
            report.fail(label, "expected this fixture to be rejected, but it passed", f"stated: ({field}) {reason}")
        elif elsewhere:
            report.fail(label, f"fails outside the stated field {field!r}:", *(str(p) for p in elsewhere))
        else:
            report.ok(f"{label} is rejected", f"stated: ({field}) {reason}", *(f"found:  {p}" for p in problems))
    examples = INVALID_DIR / "mcp-examples.json"
    if examples.exists():
        check_examples(report, examples, tools_schema, expect_valid=False)
    if len(paths) < MIN_INVALID:
        report.fail("enough invalid fixtures", f"found {len(paths)}, need {MIN_INVALID}")


def main() -> int:
    report = Report()
    schemas = check_schemas(report)
    if len(schemas) == 3:
        validators = {name: Draft202012Validator(schema) for name, schema in schemas.items()}
        check_readme(report, validators, schemas["mcp-tools"])
        check_valid_fixtures(report, validators, schemas["mcp-tools"])
        check_invalid_fixtures(report, validators, schemas["mcp-tools"])
    if report.failures:
        print(f"\nFAILED: {report.failures} of {report.checks} checks failed")
        return 1
    print(f"\nOK: {report.checks} checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
