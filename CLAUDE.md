# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

A **template** for .NET 10 modular monoliths. It ships only the reusable core (`Shared` folders, test harness, tooling). Modules and hosts are added by the projects built from it, so `Shared` must stay generic: no business code, nothing tied to one module.

The one exception is `Foosball` (with its `Foosball.Api` and `Foosball.Migrator` hosts): a **reference module** showing how the pieces fit together (aggregates, value objects, commands/queries, validators, domain events, module DbContext, initializer, background service). Projects built from the template delete it and add their own modules; nothing in `Shared` may depend on it.

## Project layout (deliberate, do not change it)

- Exactly **one** `Domain`, **one** `Application` and **one** `Infrastructure` project. Never create a project per module.
- Plus optional `Infrastructure.Shared.<Technology>` projects (today `Infrastructure.Shared.Api`, later `Infrastructure.Shared.Playwright`) in `src/`, reserved for heavy or host-kind-specific dependencies (web framework, browser…). They hold no module code, reference no module and not `Domain` / `Application` / `Infrastructure`, and are referenced only by the hosts that need them.
- Each of these three projects holds a `Shared/` folder plus **one folder per module**:

  ```text
  src/Domain/          Shared/  Orders/  Billing/
  src/Application/     Shared/  Orders/  Billing/
  src/Infrastructure/  Shared/  Orders/  Billing/
  ```

- Hosts are the only per-module projects: one project per host in `src/Hosts/` (solution folder `/Hosts/`), named `<Module>.<HostKind>`, e.g. `Orders.Api`, `Orders.Worker`, `Billing.Api`. A host wires up `Shared` plus its own module only.
- Dependency direction: `Domain` ← `Application` ← `Infrastructure` ← hosts, and `Infrastructure.Shared.*` ← hosts. `Domain` references no package.
- A heavy or host-kind-specific dependency never goes in `Infrastructure`: it gets (or joins) an `Infrastructure.Shared.<Technology>` project, so hosts that do not need it (e.g. `Foosball.Migrator`) do not pull it in.

### Module boundaries

A module folder may use its own module and `Shared`, never another module's folder. `Shared` never uses a module. Because the three core projects are shared by all modules, the compiler cannot isolate them: `internal` hides types from hosts, not from other modules.

Architecture tests will enforce these boundaries in a later PR. Until then, respect them by hand.

## How the pieces fit

- **Namespaces follow folders.** `RootNamespace` is empty, so code in `src/Application/Orders/` lives in `Application.Orders…`. Assembly names get a `ModularMonolith.` prefix (`Directory.Build.props`).
- **Commands and queries** (`Application/Shared/Messaging`): `ICommand`, `ICommand<T>` and `IQuery<T>`, with handlers returning `Result` / `Result<T>` (`Domain/Shared/Result.cs`; a failure carries an `Error(Code, Description)`). No mediator: callers inject `ICommandHandler<TCommand>` or `IQueryHandler<TQuery, T>` directly.
- **The pipeline is decorators built at registration.** `AddCommandHandler` / `AddQueryHandler` (`Application/Shared/Extensions/ServiceCollectionExtensions.cs`) wrap the handler in `ValidationBehavior` (commands only, runs every `IValidator<TCommand>`), then `LoggingBehavior`. A handler registered any other way skips the pipeline.
- **Registration is explicit and happens inside the layer.** Those helpers and `DomainEventsDispatcher` are `internal`, so each module registers its own types from within `Application` / `Infrastructure` and exposes public `Add…` extension methods for its hosts. No assembly scanning. Startup work goes in an `IModuleInitializer`, aggregated through DI (`IEnumerable<IModuleInitializer>`).
- **Persistence:** each module has its own `DbContext` targeting its own database, deriving from `Infrastructure/Shared/Persistence/ApplicationDbContext` (no `DbSet`, implements `IUnitOfWork`). SQLite via `Microsoft.EntityFrameworkCore.Sqlite`.
- **Domain events:** raised with `AggregateRoot.Raise(...)`. `ApplicationDbContext.SaveChangesAsync` collects them from tracked aggregates, saves, **then** dispatches them in the same DI scope to every registered `IDomainEventHandler<TEvent>`. Nothing saves on a handler's behalf: a handler that changes tracked entities must call `SaveChangesAsync` itself. If a handler throws, the data is already saved and the events are not replayed (no outbox).
- **Logging (Serilog + Seq):** every host calls `builder.Services.AddSerilogLogging(builder.Configuration)` (`Infrastructure/Shared/Logging`), which reads the host's `Serilog` section and adds an `ApplicationVersion` property. Sinks are pure configuration: `appsettings.Development.json` writes to `Console`, `appsettings.Production.json` to `Seq` (`serverUrl`, `apiKey` placeholder `__SEQ_API_KEY__` replaced by the deployment, e.g. `Serilog__WriteTo__0__Args__apiKey`). A new host only sets its own `Serilog:Properties:ApplicationName`.
- **API hosts** call `AddApiDocumentation()` and `MapApiDocumentation()` (project `Infrastructure.Shared.Api`, namespaces `Infrastructure.Shared.Api.Extensions` and `Infrastructure.Shared.Api.Abstractions`, referenced only by API hosts; like `AddSerilogLogging`, they belong to no module) for URL-segment versioning (`Asp.Versioning`), one OpenAPI document per version (`/openapi/v1.json`) and the Scalar UI (`/scalar`). Endpoints go in the group returned by `MapApiVersion(1)` (`/api/v1`). A new version passes it to `AddApiDocumentation(1, 2)` and gets its own `MapApiVersion(2)` group. API hosts also call `AddGlobalExceptionHandler()` (an `IExceptionHandler` registered with `AddProblemDetails()`) and put `app.UseExceptionHandler()` first in the pipeline, before `UsePathBase`, so it also covers the middlewares below it: an unhandled exception is logged and answered as a 500 `ProblemDetails` that never exposes the exception message, and a client disconnect (`OperationCanceledException` on an aborted request) is a bodyless 499, not logged as an error.
- **Hosts without a request scope** (workers, consumers) use `ScopedExecutor` (`Infrastructure/Shared/Hosting`, registered by the host with `AddScopedExecutor()`, like `AddSerilogLogging`: it belongs to no module) to resolve one service per scope, typically a handler: `ExecuteAsync<ICommandHandler<TCommand>>(...)`, or `ExecuteAsync<TService, TResult>(...)` to get the result. Each handler saves on its own, so one call is one unit of work. Never use it from a request handler or an endpoint: it creates a sibling scope, i.e. a second `DbContext`. A hosted service inside an ASP.NET Core host (like the Foosball referee) is fine, as it has no request scope.

## The Foosball reference module

A foosball (table football) league: `Player` (name + Elo rating) and `Match` (first to 10 goals). The robot referee (`MatchSimulationJob`, a `BackgroundService` hosted by `Foosball.Api`) works like this: each tick it plays a random goal in every match in progress, or kicks off a new one between two random players. Finishing a match raises `MatchFinished`, whose handler updates the Elo ratings and saves itself; a 10-0 also raises `FannyAchieved`.

- Wiring: `AddFoosballApplication()` and `AddFoosballInfrastructure(configuration)` (standard `ConnectionStrings:Foosball`, required and checked at registration, no default, a leftover `__PLACEHOLDER__` is rejected; each host's `appsettings.json` holds the placeholder `__SQLITE_CONNECTION_STRING__` as the whole connection string, e.g. `Data Source=/data/foosball.db`, for the deployment to replace, `appsettings.Development.json` points it at the git-ignored SQLite file `foosball.db`, `appsettings.Production.json` only configures the Seq sink). `FoosballModuleInitializer` applies the EF Core migrations (`MigrateAsync`, in `Infrastructure/Foosball/Persistence/Migrations`) and seeds four players. Hosts never run initializers themselves: `Foosball.Migrator` (a one-shot host) does, so run it before `Foosball.Api` on a fresh database (`dotnet run --project src/Hosts/Foosball.Migrator`).
- The module has its own `IFoosballUnitOfWork` (implemented by `FoosballDbContext`) so several modules never compete for `IUnitOfWork`.
- `Foosball.Api` (minimal API, single `GET /api/v1/foosball`, versioned and documented through the shared API helpers above; plus the referee as a hosted service): returns the matches in progress, or the players ranked by rating when there are none. Routes live in `IEndpoint` classes (`Endpoints/`; `IEndpoint` (`Abstractions/`) and the `AddEndpoints` / `MapEndpoints` helpers (`Extensions/`) come from `Infrastructure.Shared.Api`), registered with `AddEndpoints(assembly)` and mapped under the v1 group by `app.MapEndpoints(app.MapApiVersion(1))`: a new route is a new class, `Program.cs` does not change. It only reuses the existing `ListInProgressMatchesQuery` / `LeaderboardQuery`. Run it: `dotnet run --project src/Hosts/Foosball.Api` (`http://localhost:5000`, per `launchSettings.json`). Health checks: `GET /health/live` runs no check (process is up), `GET /health/ready` runs the checks tagged `HealthCheckTags.Ready` (the module registers its SQLite check in `AddFoosballInfrastructure`).
- The referee starts with the API and has no switch: it is meant for a single instance. With several API instances each one would run its own referee, so a project that scales the API out moves such work to a dedicated `<Module>.Worker` host. It resolves its handlers through `ScopedExecutor` (tick interval: `MatchSimulation:TickInterval`).
- Docker: each host (`Foosball.Api`, `Foosball.Migrator`) has a `Dockerfile` next to its `.csproj` (build context = repo root, non-root user, SQLite in `/data`, `BUILD_VERSION` build arg set as the assembly version, i.e. the logged `ApplicationVersion`); `docker-compose.yml` at the root runs Seq, `foosball-migrator` first, then the Api (`http://localhost:5000/foosball/scalar`, referee included, healthcheck on `/health/ready`) on a shared volume (`docker compose up --build`). Production settings come from env vars (`ConnectionStrings__Foosball`, `Serilog__WriteTo__0__Args__apiKey` fed by `SEQ_API_KEY`); `REGISTRY` and `BUILD_VERSION` name and tag the built images. Each `Dockerfile` copies `src/` then restores, so nothing lists the referenced projects; a comment in it explains how to split the restore for a better layer cache.

## Commands

The SDK is pinned to 10.0.401 (`mise.toml` and `global.json`). Tests run on **Microsoft.Testing.Platform** (`global.json`), so `dotnet test` takes MTP options, not VSTest ones.

```bash
mise run dotnet:build --solution ModularMonolith.slnx
dotnet test                                     # all tests
dotnet test --project tests/Architecture.Tests  # one project
dotnet test --project tests/Architecture.Tests --filter-method "*Domain_Always_HasNoDependencyOnApplication"  # one test
mise run dotnet:ci:tests                        # the test commands CI runs
mise run dotnet:ci:format                       # the format checks CI runs (style + analyzers, severity info)
dotnet format --verify-no-changes               # stricter than CI: also checks whitespace and charset
mise run pre-commit:run-all                     # gitleaks, whitespace, YAML (prek)
```

CI (`.github/workflows/ci.yml`, triggered by `pull_request` only) runs three independent jobs in parallel: pre-commit; `dotnet format --no-restore --severity info --verify-no-changes`; and restore, build (with `-p:TreatWarningsAsErrors=true`, CI only) and tests. A `concurrency` group `ci-<ref>` cancels superseded runs.

Tools and tasks come from `mise` (`mise.toml`): `dotnet:build`, `dotnet:lint` and `pre-commit:*` are shared tasks from `jterral/mise-tasks`; tasks specific to this repository live in `.mise-tasks/`.

## Dependencies

- Central Package Management, split in two: `src/Directory.Packages.props` and `tests/Directory.Packages.props`. Versions go there, never in a `.csproj`.
- `packages.lock.json` files are committed. A package change updates them on restore; commit them with it.

## Tests

- `Architecture.Tests` (ArchUnitNET) already enforce layer direction, `internal` handlers, `*CommandHandler` / `*QueryHandler` suffixes, `*Validator` classes living in Application, entities not being records, and the `Infrastructure.Shared.Api` boundaries (Domain, Application and Infrastructure never depend on it, it depends on none of them). `ProjectReferenceTests` reads the `.csproj` files (ArchUnitNET only sees types) to check that only hosts reference an `Infrastructure.Shared.*` project. Rules use `.WithoutRequiringPositiveResults()` so they pass on the empty template.
- Rules that need a matching type (handler in the same namespace as its command/query, `IValueObject` being a sealed record) are inert on the empty template and activate on their own once such a type exists. There is no `Skip` to remove.
- `Infrastructure.Shared.Api.UnitTests` (`$(AssemblyName).UnitTests` naming) covers the `Infrastructure.Shared.Api` project, which exposes its internals to it. A new `Infrastructure.Shared.<Technology>` project gets its own `.UnitTests` project, and every test project is listed explicitly in `ModularMonolith.slnx`, `.github/workflows/ci.yml` and `.mise-tasks/dotnet/ci/tests.sh` (`dotnet:ci:tests`): add it to all three.
- `Application` exposes its internals to `Application.UnitTests`, and `Infrastructure` to `Infrastructure.UnitTests` and `Infrastructure.DbTests` (`InternalsVisibleTo`), which is how the `internal` helpers, behaviors and dispatcher are tested. Both also expose them to `DynamicProxyGenAssembly2` so Moq can mock internal types; types used as generic arguments of a mocked interface must be `public` in the test project.
- Use Moq for dependencies, except for `IDomainEventHandler<T>`: Moq intercepts its default interface method, so tests use small real handler classes.
- `Infrastructure.DbTests` run against in-memory SQLite: no Docker or external database needed. `ApplicationDbContextTests` pin the domain event semantics described above.
- `Foosball.Api.IntegrationTests` runs the real `Foosball.Api` host in memory (`WebApplicationFactory<Program>`; `Foosball.Api` exposes its internals to it) against a throwaway SQLite file migrated through the `IModuleInitializer`s, and without the referee so the data is deterministic. It covers what no unit test sees: the `UsePathBase` + versioning + endpoint mapping, the OpenAPI document, the health checks and the exception handler (through a test-only `IEndpoint` that throws). Each test builds its own host and database. A new API host gets its own `<Host>.IntegrationTests` project, listed like the others in `ModularMonolith.slnx`, `ci.yml` and `.mise-tasks/dotnet/ci/tests.sh`.
- `Testing.Shared` holds helpers shared by every test project (`AssertEx`).

## Conventions

- C# rules live in the APM-managed skill `.claude/skills/csharp-conventions/SKILL.md` (do not edit it by hand, `apm.yml` / `apm.lock.yaml` own it): no MediatR, AutoMapper or FluentAssertions; xUnit v3 + Moq; never mock `ILogger<T>` (use `NullLogger<T>.Instance`); test naming and structure; primary constructors for dependency injection, with each parameter copied into a `private readonly` `_field` and only the field used in the body (not for records, nor for parameters only forwarded to the base class, e.g. `DbContext(options)`; see `MatchSimulationJob`).
- Commits follow Conventional Commits, checked by a pre-commit `commit-msg` hook. Allowed types: `fix feat test ci chore refactor wip`. PR titles must be semantic **with a scope** (`.github/workflows/pr-lint.yml`).
