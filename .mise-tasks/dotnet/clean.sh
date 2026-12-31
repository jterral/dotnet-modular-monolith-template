#!/usr/bin/env bash
#MISE description="Clean build outputs"
#MISE depends=["dotnet:check-prerequisites"]

set -euo pipefail

dotnet clean
