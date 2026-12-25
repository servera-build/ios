#!/bin/zsh
# Tries Search's ranking and index with the cases of the dashboard's own tests
# (web/src/features/search/*.test.ts), without building the app: tools/search/check.sh
set -e
cd "${0:A:h}/../.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
# The actions of a service, without what performs them and how their buttons look.
sed '/^extension CanvasService/,$d' Servera/Pages/Service/ServiceActions.swift | sed -e '/static func of(_ item/,/^    }$/d' -e '/var button: PillStyle/,/^    }$/d' > "$out/ServiceActions.swift"
{ echo 'import Foundation'; for name in ProjEnvironment ProjAttention; do sed -n "/^struct $name/,/^}\$/p" Servera/Views/Project/ProjAPI.swift; done } > "$out/ProjAPI.swift"
cp tools/search/main.swift "$out/main.swift"
swiftc -O -swift-version 6 -o "$out/check" "$out/main.swift" "$out/ServiceActions.swift" "$out/ProjAPI.swift" \
  Servera/Pages/Search/{SearchRank,SearchLine,SearchIndex,SearchSettings,SearchVisits}.swift Servera/API/{Models,JSONValue}.swift \
  Shared/{Words,Format,Each}.swift Servera/Frame/Place.swift Servera/Design/Icons.generated.swift 2>&1 | { grep -E "error" || true; }
cp Shared/words.json "$out/"
"$out/check"
