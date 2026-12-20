# Scatter architecture (C4)

Structurizr DSL for the [C4 model](https://c4model.com/): context, containers, components, plus deployment and a few runtime flows.

Source of truth for behavior remains [`SPEC.md`](../../SPEC.md). This workspace maps those contracts onto diagrams; it does not replace them.

## Views

| Key | Level | What it shows |
|-----|-------|----------------|
| `SystemContext` | 1 | Mac user, Scatter, Finder, installed apps, Dock, pasteboard, Quick Look, web, macOS (incl. Launch Services) |
| `Containers` | 2 | App process, Application Support library, `.scatterlib` archives |
| `Components` | 3 | In-process modules (shell, store, UI, drag, ingest, persistence, open, …) |
| `Presentation` / `CanvasInteraction` / `OpenAndPersist` | 3 | Focused slices of the component diagram |
| `ShowLauncher`, `OpenTile`, `IngestDrop`, `PersistLibrary`, `RestoreSnapshot` | dynamic | Main runtime paths (component level) |
| `DevDeployment` / `InstalledDeployment` | deployment | Scatter Dev vs installed Scatter, with separate libraries |

Code-level (C4 level 4) is the Swift under `Scatter/`; it is not diagrammed here.

## Render

[c4studio](https://geoffkoh.github.io/c4studio/) Studio at [http://127.0.0.1:8090](http://127.0.0.1:8090) (installs c4studio via pipx/uv if missing; extra args go to `c4 webapp`, e.g. `--viewer`):

```bash
scripts/c4studio.sh
```

Arranged positions go to `workspace.layout.json` (gitignored, per-user).

Or Structurizr `local` (same role as the old Lite app). Requires Java 21+.

```bash
curl -O https://download.structurizr.com/structurizr.war
java -jar structurizr.war local docs/architecture
```

Open [http://localhost:8080](http://localhost:8080).

With Docker:

```bash
docker run -it --rm -p 8080:8080 \
  -v "$PWD/docs/architecture:/usr/local/structurizr" \
  structurizr/structurizr local
```

Or paste `workspace.dsl` into the [Structurizr playground](https://playground.structurizr.com/).

Validate:

```bash
java -jar structurizr.war validate -workspace docs/architecture/workspace.dsl
```
