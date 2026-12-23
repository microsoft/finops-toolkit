#!/bin/bash
# Deployment script: downloads the versioned release ZIP and applies the selected extras profile.
# Runs inside the AzureCLI deployment script container as the agent apply identity.
set -euo pipefail

echo "Agent: $agentName ($resourceGroupName)"
echo "Archive: ${recipeArchiveUri%%\?*}"

if [[ ! "$recipeArchiveUri" =~ ^[Hh][Tt][Tt][Pp][Ss]:// ]]; then
  echo "recipeArchiveUri must use HTTPS." >&2
  exit 1
fi

if [[ ! "$recipeArchiveSha256" =~ ^[a-fA-F0-9]{64}$ ]]; then
  echo "recipeArchiveSha256 must be a 64-character hexadecimal SHA-256 digest." >&2
  exit 1
fi

curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 -o recipe.zip "$recipeArchiveUri"
echo "$(printf '%s' "$recipeArchiveSha256" | tr '[:upper:]' '[:lower:]')  recipe.zip" | sha256sum -c -
python3 -m zipfile -e recipe.zip recipe

case "$(printf '%s' "$costSourceMode" | tr '[:upper:]' '[:lower:]')" in
  native) extras_file="recipe/extras-native.json" ;;
  hub) extras_file="recipe/extras-hub.json" ;;
  *) echo "Unsupported cost source mode: $costSourceMode" >&2; exit 1 ;;
esac
[[ -f "$extras_file" ]] || { echo "Extras file not found in release archive: $extras_file" >&2; exit 1; }

bash recipe/apply-extras.sh "$subscriptionId" "$resourceGroupName" "$agentName" "$extras_file"
