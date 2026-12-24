#!/bin/zsh
# Builds the Windows app into dist/NRVL-Display-Toggle-<version>.exe, on a Mac, Linux or Windows computer.
# Needs the .NET SDK 10 (https://dotnet.microsoft.com). Extra arguments go to `dotnet build`.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(sed -n 's/.*<Version>\(.*\)<\/Version>.*/\1/p' windows/NRVLDisplayToggle.csproj)
EXE="dist/NRVL-Display-Toggle-$VERSION.exe"
OUT="$PWD/build/windows"
dotnet run --project windows/tests --artifacts-path "$OUT-tests"
dotnet build windows/NRVLDisplayToggle.csproj -c Release --artifacts-path "$OUT" --nologo -v quiet "$@"
mkdir -p dist
cp "$OUT/bin/NRVLDisplayToggle/release/NRVL Display Toggle.exe" "$EXE"
shasum -a 256 "$EXE" | tee "$EXE.sha256"
echo "Built $EXE"
