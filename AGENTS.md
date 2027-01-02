# Scatter — agent instructions

## Before coding

- Behavior or contracts in [`SPEC.md`](SPEC.md): read and follow that file.
- Prefer paths under **Where truth lives** in `SPEC.md`; do not invent parallel stores, openers, or persistence paths.

## New feature work

- Apply the new behavior going forward: new actions, newly created items, and later enrichment of those items.
- Leave already-saved library data as stored (tile labels, settings, sidecars, leftover formats) unless the user explicitly asks to migrate or rewrite existing items.
- Existing libraries must still load. Persistence load, backup, and seed contracts in `SPEC.md` still apply.

## When finishing a change

- If `SPEC.md` contracts changed: update it in the same change set (contracts/invariants only — point at source for mechanics).
- After Swift edits: verify per `SPEC.md` **Build / run** before claiming done.

## Do not

- Reintroduce `SPEC.md` non-goals (Spotlight, Sparkle, licensing, Windows/iOS, App Management TCC / security-scoped target bookmarks) unless the user explicitly asks.
