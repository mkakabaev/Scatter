# Scatter — agent instructions

## Before coding

- Behavior or contracts in [`SPEC.md`](SPEC.md): read and follow that file.
- Prefer paths under **Where truth lives** in `SPEC.md`; do not invent parallel stores, openers, or persistence paths.

## When finishing a change

- If `SPEC.md` contracts changed: update it in the same change set (contracts/invariants only — point at source for mechanics).
- After Swift edits: verify per `SPEC.md` **Build / run** before claiming done.

## Do not

- Reintroduce `SPEC.md` non-goals (Spotlight, Sparkle, licensing, Windows/iOS, App Management TCC / security-scoped target bookmarks) unless the user explicitly asks.
