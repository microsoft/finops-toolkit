#!/bin/bash
# Deployment script: downloads the versioned release ZIP and applies the selected extras profile.
# Runs inside the AzureCLI deployment script container as the agent apply identity.
set -euo pipefail

echo "Agent: $agentName ($resourceGroupName)"
echo "Archive: $recipeArchiveUri"

curl -fsSL --retry 3 -o recipe.zip "$recipeArchiveUri"
echo "${recipeArchiveSha256,,}  recipe.zip" | sha256sum -c -
python3 -m zipfile -e recipe.zip recipe

case "${costSourceMode,,}" in
  native) extras_file="recipe/extras-native.json" ;;
  hub) extras_file="recipe/extras-hub.json" ;;
  *) echo "Unsupported cost source mode: $costSourceMode" >&2; exit 1 ;;
esac
[[ -f "$extras_file" ]] || { echo "Extras file not found in release archive: $extras_file" >&2; exit 1; }

bash recipe/apply-extras.sh "$subscriptionId" "$resourceGroupName" "$agentName" "$extras_file"
