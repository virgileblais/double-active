# Double Active releases

Every changed app gets a new version and a new build number unless the user explicitly specifies an exception. Never reuse a released pair for different software.

Use `make dmg` for delivery. It advances both numbers for changed app inputs and verifies the app and Control Center extension. Commit `Config/Shared.xcconfig` and `Releases.tsv` together when they change. Use `make debug` for development builds.
