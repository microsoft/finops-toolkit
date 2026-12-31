# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

Describe 'Optimization engine workbooks' {
    BeforeDiscovery {
        $folder = Join-Path $PSScriptRoot '../../../optimization-engine/views/workbooks'
        $workbooks = Get-ChildItem $folder -Filter '*.json' | ForEach-Object { @{ Name = $_.BaseName; Path = $_.FullName } }
    }

    It '<Name> does not hardcode a release tag' -ForEach $workbooks {
        Get-Content $Path -Raw | Should -Not -Match 'finops-toolkit/(refs/tags/)?v\d'
    }

    It '<Name> replaces the release tag placeholder during deployment' -ForEach $workbooks {
        if ((Get-Content $Path -Raw).Contains('$$ftktag$$'))
        {
            $bicep = Get-Content ([IO.Path]::ChangeExtension($Path, '.bicep')) -Raw
            $bicep.Contains("'refs/tags/`$`$ftktag`$`$', ftkRef)") | Should -BeTrue
            $bicep.Contains("contains(loadTextContent('../../ftkver.txt'), '-') ? 'refs/heads/dev' : 'refs/tags/`${loadTextContent('../../ftktag.txt')}'") | Should -BeTrue
        }
    }
}
