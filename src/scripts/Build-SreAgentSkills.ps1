# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $DestDir
)

$ErrorActionPreference = 'Stop'
$learnRevision = '9b16b5c7c7716949c83fc4bbdc448e0ada7f93a3'
$learnRepo = 'MicrosoftDocs/Agent-Skills'
$learnSkills = @{}
$toolkitSkillPath = Join-Path $PSScriptRoot '../templates/agent-plugin/skills/finops-toolkit'

foreach ($script in 'apply-extras.sh', 'apply-recipe.sh')
{
    $scriptPath = Join-Path $DestDir "bicep/$script"
    $scriptText = [IO.File]::ReadAllText($scriptPath)
    [IO.File]::WriteAllText($scriptPath, $scriptText.Replace("`r`n", "`n"))
}

foreach ($profile in 'native', 'hub')
{
    $profilePath = Join-Path $DestDir "extras-$profile.json"
    $extras = Get-Content -LiteralPath $profilePath -Raw | ConvertFrom-Json -AsHashtable -Depth 100

    foreach ($skill in $extras.skills)
    {
        $name = $skill.metadata.name
        $files = @()
        switch ($name)
        {
            { $_ -in 'azure-cost-management', 'azure-quotas' } {
                if (-not $learnSkills.ContainsKey($name))
                {
                    $url = "https://raw.githubusercontent.com/$learnRepo/$learnRevision/skills/$name/SKILL.md"
                    $learnSkills[$name] = (Invoke-WebRequest -Uri $url -MaximumRedirection 0 -TimeoutSec 30).Content
                }
                $content = $learnSkills[$name]
                $files = @(@{
                    filePath = 'SOURCE.md'
                    content = "Microsoft, [$name](https://github.com/$learnRepo/blob/$learnRevision/skills/$name/SKILL.md), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Skill text is unmodified."
                })
            }
            'finops-toolkit' {
                $content = Get-Content -LiteralPath (Join-Path $toolkitSkillPath 'SKILL.md') -Raw
                $references = Join-Path $toolkitSkillPath 'references'
                $files = @(Get-ChildItem -LiteralPath $references -File -Recurse | Sort-Object FullName | ForEach-Object {
                    if ($_.LinkType)
                    {
                        throw "The FinOps toolkit skill reference '$($_.Name)' must be a regular file."
                    }
                    @{
                        filePath = 'references/' + [IO.Path]::GetRelativePath($references, $_.FullName).Replace('\', '/')
                        content = Get-Content -LiteralPath $_.FullName -Raw
                    }
                })
            }
            default { throw "Unsupported SRE Agent skill '$name' in $profilePath" }
        }

        if ($content -notmatch ('\A---\r?\nname: ' + [regex]::Escape($name) + '\r?\ndescription: ([^\r\n]+)'))
        {
            throw "The source for '$name' has unexpected skill metadata."
        }
        $skill.metadata.description = $Matches[1]
        $skill.skillContent = $content
        $skill.additionalFiles = $files
    }

    $extras | ConvertTo-Json -Depth 100 -Compress | Set-Content -LiteralPath $profilePath -Encoding utf8NoBOM
}
