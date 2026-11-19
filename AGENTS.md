# AGENTS.md

E-JUST fork of the Anyplace indoor-navigation platform. Main components:
Scala/Play backend + web suite (`server/`, `clients/web/`), Flutter clients under `clients/flutter/` (`anyplace_campusfind`, `campusfind_outdoor`), and legacy Android apps under `clients/android-new/`.

## Flutter clients (`clients/flutter/*`)

Run Flutter commands from the specific app directory (each has its own `pubspec.yaml`/`android/`):

```bash
flutter pub get
flutter analyze        # lint (flutter_lints)
flutter test
flutter run
```

- Dart/Flutter: SDK `^3.12.2` per app `pubspec.yaml` (`environment.sdk`). Both apps are Android-first, E-JUST-scoped (no campus picker) and share a similar Anyplace/CampusFind architecture.
- Config via `--dart-define`: `SERVER_URL`, `CAMPUS_CUID`, `CAMPUS_NAME`, `OSRM_URL` (defaults in `lib/config/api_config.dart`; `OSRM_URL` defaults to HTTPS `router.project-osrm.org`). `CAMPUS_IDS` is not supported.
- Google Maps key: `android/app/src/main/AndroidManifest.xml` uses `${MAPS_API_KEY}`; `android/app/build.gradle.kts` injects it from `android/local.properties` (`MAPS_API_KEY=...`, gitignored) or the `MAPS_API_KEY` environment variable. It is **not** a Dart define.
- Tests: `flutter test` is the default (fake-backed). Live-backend smoke tests are opt-in: `flutter test --dart-define=LIVE_SMOKE=true test/live_integration_smoke_test.dart`. `test/*_test.dart.disabled` files are intentionally excluded by the runner — do not rename to "restore" coverage. Widget tests mounting the map shell must install `FakeGoogleMapsPlatform` from `test/helpers/fake_google_maps_platform.dart`.
- **Trap:** the repo root contains a stale duplicate Flutter app (`lib/`, `pubspec.yaml`, no `android/`). Never run Flutter commands from the repo root; always `cd` into the target app under `clients/flutter/`.

### `clients/flutter/anyplace_campusfind`
- Default backend `https://map.beout.ai` (`lib/config/api_config.dart`); package/app `eg.edu.ejust.anyplace_campusfind` / "CampusFind".
- `lib/` layout: `config/ models/ repositories/ datasources/ services/ providers/ viewmodels/ views/ widgets/ utils/` (app README structure notes may be stale).

### `clients/flutter/campusfind_outdoor`
- Default backend `https://ejustgo.ejust.edu.eg` (`lib/config/api_config.dart`); package/app `eg.edu.ejust.campusfind_outdoor` / "CampusFind Outdoor".
- `lib/` layout: `config/ datasources/ models/ providers/ repositories/ services/ utils/ viewmodels/ views/ widgets/` (app README's `data/ state/ screens/ ui/` tree is stale).
- Assets include KMZ/gate-policy files declared in `pubspec.yaml` under `assets/navigation/` and `assets/config/`.

## Backend: `server/` (Scala 2.13.6 / Play 2.8.8 / MongoDB)

- Pinned toolchain: SBT 1.5.8, Scala 2.13.6, Play 2.8.8 (`server/project/build.properties`, `server/build.sbt`); **OpenJDK 17** for build/run.
- Java 17 needs Guice/CGLIB reflection opens (`--add-opens=java.base/java.lang=ALL-UNNAMED` etc.) — see `start.sh` and `anyplace.service`.
- Tests: `cd server; sbt test`. Mongo-backed specs (`SecurityRegressionSpec`, `CampusContractSpec`) are skipped unless `RUN_MONGO_INTEGRATION_TESTS=true` and `MONGODB_TEST_*` are set (`server/test/resources/application.conf`). `ApplicationSpec`/`ValidateSpec` run without Mongo.
- Specs receive **gzip-compressed** responses; decompress before parsing (see `extractString` helpers).
- Config is layered: `conf/application.conf` includes `app.base.conf` + `app.play.conf` + `app.private.conf`. Copy `conf/app.private.example.conf` -> `app.private.conf`; it reads env refs (`${?PUBLIC_BASE_URL}`, `${MONGODB_*}`, `${?GOOGLE_CLIENT_ID}`). Never commit it or real secrets.
- Local run: `./start.sh` requires `APPLICATION_SECRET` + `MONGODB_*` (rejects `CHANGE_ME_*`, enforces loopback Mongo, selects Java 17); logs to `anyplace.log`. `./stop.sh` / `./status.sh` manage it.
- `server/anyplace_tiler/` is a Linux-only bash/Python/ImageMagick pipeline; it will not run on Windows.

## Web suite: `clients/web/`

- Legacy AngularJS/Bower/Grunt apps (`anyplace_architect`, `anyplace_viewer`, `anyplace_viewer_campus`, `developers` Swagger UI, `shared`).
- Build + stage into `server/public/` with `scripts/build-web-assets.sh` (runs `npm ci`, `bower install --allow-root`, `npx --no-install grunt deploy`). Node 22 / npm 10 pinned — always `npm ci`, never unlocked `npm install`.

## Android apps: `clients/android-new/`

- `logger` / `navigator`, package IDs `eg.edu.ejust.anyplace.{logger,navigator}` (see `docs/adr/0001-*.md`).
- Requires submodules `clients/android-new/lib-android` and `clients/core/lib` (`git submodule update --init --recursive`; SSH remotes = external dependency).
- Gradle 6.5.1 wrapper cannot run on JDK 17 — Android builds need a separate local **OpenJDK 11** for Gradle, even though the backend uses 17.
- `clients/android/` and `clients/deprecated/` are legacy — do not modify.

## Verification (Windows dev host)

Contract checks run under PowerShell and read the repo; run them after changing server config, startup scripts, toolchain pins, or web build:

```powershell
powershell scripts/Test-ToolchainContract.ps1
powershell scripts/Test-StartupContract.ps1
powershell scripts/Test-SecretContainment.ps1   # needs ripgrep (rg) on PATH
powershell scripts/Test-BackendTestBaseline.ps1
powershell scripts/Test-WebAssetContract.ps1
```

On the Ubuntu VM, `scripts/verify-ubuntu-toolchain.sh [--with-android]` validates the toolchain without starting services.

## Deployment / operations

- Production target is **Ubuntu Server 22.04 LTS only**; the Windows host is dev/investigation. Toolchain contract: `docs/recovery/UBUNTU_22.04_TOOLCHAIN.md`. Deploy flow (manual host provisioning): `docs/recovery/PHASE_2_STAGING_RUNBOOK.md`, then Phase 3/4 runbooks.
- `install.sh` is legacy/unmaintained, and `dev-start.ps1` has hardcoded paths from another machine — do not rely on either.
- `anyplace.service` runs as user `anyplace` from `/opt/anyplace`, loading secrets from `/etc/anyplace/anyplace.env` (0600). Secrets must never be embedded in the unit or committed.
- MongoDB must stay authenticated and loopback-bound; analytics is disabled by default. Never expose port 27017.

## Repo notes

- No CI is configured; verification is the manual commands/scripts above.
- `.env`, `server/.env`, `clients/.env` are gitignored copies of `.env.example`; `.sdkmanrc` pins `java=17.0.19-tem`.
- `README.md`/root scripts include legacy setup guidance (`install.sh`, `dev-start.ps1`); trust `AGENTS.md`, `docs/recovery/UBUNTU_22.04_TOOLCHAIN.md`, and executable scripts/config over prose when they conflict.
- Do not fabricate official DNS, TLS, map keys, or signing material — mark dependent work `EXTERNAL DEPENDENCY`.
