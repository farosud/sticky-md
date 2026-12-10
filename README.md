# sticky.md

**Sticky notes your agents can write on.**

sticky.md is an open format for smart sticky notes: every note is a plain Markdown file with a small YAML header,
so your notes stay readable in any editor and any agent can read and write them, directly or through MCP.

This repo holds the open parts:

- [`spec/`](spec/): the file format and MCP spec (draft, CC BY 4.0)
- `StickyKit`: the Swift library that parses and safely writes sticky.md notes (MIT)
- `sticky-mcp`: a local MCP server for a notes folder (MIT, coming soon)
- [`landing/`](landing/): the landing page source

The sticky.md Mac app is built on StickyKit.

Status: early development. Nothing is released yet.

## Build

Requires Xcode 16+ (Swift 6) on macOS 15+.

```
swift build
swift test
swift format lint --strict --recursive Package.swift Sources Tests
```

## Contributing

See [AGENTS.md](AGENTS.md) for conventions. All changes go through pull requests.

## License

Code: [MIT](LICENSE). Spec (`spec/`): [CC BY 4.0](spec/LICENSE).
