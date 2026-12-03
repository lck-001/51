param([Parameter(Mandatory=$true)][string]$FlutterSdk,[ValidateSet('Debug','Release')][string]$Mode='Release')
$ErrorActionPreference='Stop'
$taskApp=Split-Path -Parent $PSScriptRoot
$taskFlutter=Join-Path $FlutterSdk 'bin/flutter.bat'
if(!(Test-Path -LiteralPath $taskFlutter)){throw 'Use an existing prepared Flutter SDK; this script does not install one.'}
$taskAudio=Join-Path $taskApp 'examples/public-example.wav'
if((Get-FileHash -LiteralPath $taskAudio -Algorithm SHA256).Hash.ToLowerInvariant() -ne 'ef6c5267ac9d2a3dfc1d1074fe06afcdb72300748c4abddbc118f304f403b44c'){throw 'Preprovided public sample integrity mismatch.'}
$taskCache=Join-Path $taskApp 'build/windows/x64/CMakeCache.txt'
if((Test-Path -LiteralPath $taskCache) -and (Select-String -LiteralPath $taskCache -Pattern 'SHIYU_.*VALIDATION_ONLY:BOOL=ON' -Quiet)){throw 'Use a separate fresh ordinary build directory; do not overwrite internal validation builds.'}
Set-Location -LiteralPath $taskApp
$taskMode='--'+$Mode.ToLowerInvariant()
& $taskFlutter build windows $taskMode --no-pub --target lib/client_demo_main.dart --dart-define=SHIYU_UI_VALIDATION_ONLY=false --dart-define=SHIYU_UI_RECOVERY_VALIDATION_ONLY=false --dart-define=SHIYU_UI_RESUME_VALIDATION_ONLY=false --dart-define=SHIYU_N3_PUBLIC_NARRATION_ONLY=false --dart-define=SHIYU_N3_ANDROID_VALIDATION_ONLY=false
if($LASTEXITCODE -ne 0){throw 'Build failed. Preserve output; no SDK, lock, asset fallback or automatic rerun is applied.'}
$taskBundle=Join-Path $taskApp ('build/windows/x64/runner/'+$Mode)
$taskExamples=Join-Path $taskBundle 'examples'
New-Item -ItemType Directory -Path $taskExamples -Force | Out-Null
Copy-Item -LiteralPath $taskAudio -Destination (Join-Path $taskExamples 'public-example.wav')
Copy-Item -LiteralPath (Join-Path $taskApp 'examples/public-example.manifest.json') -Destination $taskExamples
Write-Output ('Built demo candidate, not launched: '+$taskBundle)
