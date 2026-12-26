# AGENTS.md

Instruction for coding agents.

## Repository structure

```
lex/
├── AGENTS.md
├── CHANGELOG.md
├── LICENSE
├── README.md          # User guide in Vietnamese: features, build, roadmap.
├── build.zig          # Steps: `test` (any host), `app`, `app-unsigned`, `run` (macOS only).
├── build.zig.zon
├── src/               # Core engine (liblex). Platform independent.
│   ├── lex.zig        # Telex engine, `lex_*` C ABI, unit and fuzz tests.
│   └── lex.h          # C header for the `lex_*` exports. Keep in sync with `lex.zig`.
├── macos/             # macOS shell app.
│   ├── Lex.swift      # Menu bar app: event tap, text replacement, hot keys, keyboard lock.
│   └── Lex.app/       # App bundle. The build writes the binary and the signature here.
├── specs/             # Telex rules specification. Reference for engine behavior.
├── scripts/           # Hermetic macOS build environment.
├── devlog/            # Development log: goals, decisions, bug analyses.
├── articles/          # Reference articles (PDF) about Vietnamese and Telex.
├── agent-threads/     # Exported Amp threads: design and review history.
└── playground/        # Experiments. Not part of the product build.
```

## Behaviors

- Rules for response:
  - Use ASD-STE100 Simplified Technical English.
  - Present the information concisely.
  - Don't provide example code unless I explicitly ask.
  - Never use dash to connect clauses.
  - Never restate the instructions, just follow them strictly.
  - Never use _first person pronouns, narratives_, you are an LLM, not a person.
- Never change @README.md and @AGENTS.md unless I request it.
- Unless user explicitly want to execute the plan / action, always confirm the plan / action before
  doing.

## Commands

- `zig` v0.16.0 is available.
- You are working inside a Guix shell container.
- Available tools: coreutils, ripgrep.
- Never download other tools, let me know if you need any.

## General coding conventions

- Naming:
  - The naming conventions are applied for both Swift and Zig code. If a more specific rule exists,
    it will be described in their own coding conventions.
  - Function: use `snake_case`, e.g. `fn snake_case() {}`, `func snake_case() {}`.
  - Variable: use `snake_case`, e.g. `var snake_case: u8;`, `var snake_case`.
  - Constant: use `snake_case`, e.g. `const snake_case: u8 = 100;`, `let snake_case`.
  - Enum value: use `snake_case`, e.g. `const SomeEnum = enum { snake_case };`,
    `enum SomeEnum { case snake_case }`.
  - Type: use `PascalCase`, e.g. `const PascalCase = struct {};`, `class PascalCase: NSObject {}`.

## Swift coding conventions

- Use `self.*` to refer to instance property, functions. This will differentiate instance
  properties, functions from the variables and functions of other scopes.

## Zig coding conventions

- Naming:
  - File: `snake_case.zig`.
- Line with is 100, format comments accordingly because `zig fmt` doesn't touch comments.
- Always consult official documentation for language syntax by using this link:
  <https://ziglang.org/documentation/master/>
- Enforce `zig fmt` for code format.
- Use TigerStyle with TigerBeetle code base as the reference
  (https://github.com/tigerbeetle/tigerbeetle). Explore the code base with The Librarian.
- Architectural conventions:
  - Never modify `Span` directly. `Span` must be replaced by new `Span` created by `init*`
    functions.
  - Every `State.add` action must decide the value for `State.buffer_modification_index` because the
    caller will need it to calculate synthetic backspaces.
  - Rewrite C header `lex.h` as a part of the edit for `lex.zig` when we changed the C ABI.
- On production build, always use `ReleaseSafe` to stop the application instead of doing wrong.
