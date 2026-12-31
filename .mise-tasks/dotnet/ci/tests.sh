#!/usr/bin/env bash
#MISE description="Run all tests as part of the CI pipeline"
#MISE depends=["dotnet:check-prerequisites"]

set -euo pipefail

dotnet test --no-build --project tests/Architecture.Tests
dotnet test --no-build --project tests/Domain.UnitTests
dotnet test --no-build --project tests/Application.UnitTests
dotnet test --no-build --project tests/Infrastructure.UnitTests
dotnet test --no-build --project tests/Infrastructure.Shared.Api.UnitTests
dotnet test --no-build --project tests/Infrastructure.DbTests
dotnet test --no-build --project tests/Foosball.Api.IntegrationTests
