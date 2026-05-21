# set PowerShell to UTF-8
[console]::InputEncoding = [console]::OutputEncoding = [System.Text.UTF8Encoding]::new()

# Env (set early so tools pick them up)
$env:GIT_SSH = "C:\Windows\system32\OpenSSH\ssh.exe"

# Load chezmoi-rendered POSIX env exports into PowerShell.
$envFile = Join-Path $HOME ".env"
if (Test-Path $envFile) {
    switch -Regex -File $envFile {
        '^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)\s*$' {
            $name = $Matches[1]
            $value = $Matches[2].Trim()
            if ($value.Length -ge 2 -and (
                ($value.StartsWith('"') -and $value.EndsWith('"')) -or
                ($value.StartsWith("'") -and $value.EndsWith("'"))
            )) {
                $value = $value.Substring(1, $value.Length - 2)
            }
            Set-Item -Path "Env:$name" -Value $value
        }
    }
}

# Load secrets if present
$secretsFile = Join-Path $HOME ".secrets.ps1"
if (Test-Path $secretsFile) { . $secretsFile }

# --- Oh My Posh ---
$omp_config = Join-Path $PSScriptRoot "jconnor.omp.json"
oh-my-posh init pwsh --config $omp_config | Invoke-Expression

# --- Terminal-Icons (deferred until first ls/dir) ---
$global:_tiLoaded = $false
$ExecutionContext.InvokeCommand.PreCommandLookupAction = {
    param($cmd, $lookupEvent)
    if (-not $global:_tiLoaded -and $cmd -in @('Get-ChildItem','ls','dir','gci')) {
        $global:_tiLoaded = $true
        Import-Module -Name Terminal-Icons -ErrorAction SilentlyContinue
    }
}

# --- PSReadLine ---
Set-PSReadLineOption -EditMode Emacs -BellStyle None -PredictionSource History
Set-PSReadLineKeyHandler -Chord 'Ctrl+d' -Function DeleteChar

# --- PSFzf (lazy-load on first chord press) ---
Set-PSReadLineKeyHandler -Chord 'Ctrl+f' -ScriptBlock {
    Import-Module PSFzf -ErrorAction SilentlyContinue
    Set-PsFzfOption -PSReadlineChordProvider 'Ctrl+f' -PSReadlineChordReverseHistory 'Ctrl+r'
    [Microsoft.PowerShell.PSConsoleReadLine]::AcceptLine()
}
Set-PSReadLineKeyHandler -Chord 'Ctrl+r' -ScriptBlock {
    Import-Module PSFzf -ErrorAction SilentlyContinue
    Set-PsFzfOption -PSReadlineChordProvider 'Ctrl+f' -PSReadlineChordReverseHistory 'Ctrl+r'
    [Microsoft.PowerShell.PSConsoleReadLine]::ReverseSearchHistory()
}

# --- Aliases ---
Set-Alias -Name vim -Value nvim
Set-Alias ll ls
Set-Alias g git
Set-Alias grep findstr
Set-Alias -Name find -Value fd
Set-Alias tig 'C:\Program Files\Git\usr\bin\tig.exe'
Set-Alias less 'C:\Program Files\Git\usr\bin\less.exe'

# --- Utilities ---
function which ($command) {
    Get-Command -Name $command -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty Path -ErrorAction SilentlyContinue
}

function Get-FilteredDir {
    param(
        [string]$Path = ".",
        [string[]]$Exclude = @('\.git', 'node_modules', '\.env', 'bin', 'obj', '__pycache__', '\.vs', 'dist', 'build', '.\.azure')
    )
    $excludeRegex = '\\(' + ($Exclude -join '|') + ')($|\\)'
    Get-ChildItem $Path -Recurse -Force | Where-Object {
        $_.FullName -notmatch $excludeRegex
    }
}
Set-Alias -Name lsf -Value Get-FilteredDir
