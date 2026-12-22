# Lex changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## 0.2.4

### Added

- Support Ladybird browser.

### Fixed

- Could not type Vietnamese in _rename Sheet_ input in Safari.
- Buffer desync when press backspace on Safari address bar with autocompletion available.
- Could not type Vietnamese in Safari when the input has inline completion.

### Changed

- Lock is no longer block mouse movement, mouse can move freely on the screen and trigger mouse
  hover but click is still blocked.

## 0.2.3

### Changed

- Refine the fuzz harness to cover the max buffer length boundary.
- Enable lock will lock both keyboard and trackpad (mouse).

## 0.2.2

### Fixed

- Use wrong replacement technique in Alfred popup when Safari is in the forefront.

## 0.2.1

### Fixed

- Web page in Safari received synthetic events out of order, cause wrong Vietnamese typing.

## 0.2.0

### Added

- Toggle keyboard lock by shortcut: `Ctrl + Opt + Cmd + L` or selection on MenuBar.

## 0.1.2

### Fixed

- Wrong handling for _QU_, this is a consonant, but the program allows putting _tone_ for _U_ in
  case: `qunf`.

### Added

- Fuzzy tests to catch unexpected cases. It catched the `qunf` case.

## 0.1.1

### Fixed

- Wrong handling for _QU_, this is a consonant, but the program allows putting _horn_ for _U_. The
  correct behavior is appending _W_ literally and change to literal input when typing _W_ right
  after _QU_.
- Wrong auto-fill handling in _QU_ case. Current, the program will auto-fill _horn_ for _U_ when
  typing _N_ (or any auto-fill triggers) after _QUƠ_, resulting _QƯƠN_ which is wrong. The corect
  behavior is treating _QU_ as a consonant, should not add _horn_ to them.

## 0.1.0

### Added

- Only display program icon on MenuBar.
- Opinionated Telex input:
  - Old tone placement: _òa_, _úy_, e.g. _hòa_, _thúy_.
  - Treat word starts with the following characters as non-Vietnamese: _f_, _j_, _w_, _z_.
  - Must place diaritic right after vowels, `d`.
  - Can place tone at the end of the word.
- Toggle Telex input: `Ctrl + Opt + Space`.
- Open at Login.
