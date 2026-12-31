#!/usr/bin/env bash
#MISE description="Initialize the foosball database"
#MISE depends=["dotnet:check-prerequisites"]

set -euo pipefail

dotnet-ef migrations add InitialCreate \
    --project ./src/Infrastructure/Infrastructure.csproj \
    --startup-project ./src/Hosts/Foosball.Migrator/Foosball.Migrator.csproj \
    --output-dir ./Foosball/Persistence/Migrations
