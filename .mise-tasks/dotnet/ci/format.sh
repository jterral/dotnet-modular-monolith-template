#!/usr/bin/env bash
#MISE description="Verify formatting without changing files"
#MISE depends=["dotnet:check-prerequisites"]

set -euo pipefail

dotnet restore --locked-mode --configfile nuget.config
dotnet format --severity info --verify-no-changes
