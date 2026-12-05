# Creates the fileER release key (first time only) and builds the signed release APK and AAB.
# Passwords are typed by you and live only in this shell's memory for the build.
$ErrorActionPreference = 'Stop'
$repo = 'sth'
$version = '0.1.0'
$keyDir = Join-Path $env:USERPROFILE '.fileer'
$keystore = Join-Path $keyDir 'fileer-release.jks'
$jdk = Join-Path $env:USERPROFILE '.jdks\jdk-17.0.21.1+2'
$keytool = Join-Path $jdk 'bin\keytool.exe'

if (-not (Test-Path $keystore)) {
    New-Item -ItemType Directory -Force $keyDir | Out-Null
    Write-Host "`nCreating the release key at $keystore" -ForegroundColor Cyan
    Write-Host "Choose a strong password (6+ characters) and save it in your password manager NOW." -ForegroundColor Yellow
    & $keytool -genkeypair -keystore $keystore -alias fileer -keyalg RSA -keysize 4096 -validity 10000 -dname 'CN=fileER'
    if ($LASTEXITCODE -ne 0) { throw 'keytool failed' }
} else {
    Write-Host "Using the existing release key at $keystore" -ForegroundColor Cyan
}

$secure = Read-Host -AsSecureString 'Release key password (for the build)'
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try {
    $env:FILEER_KEYSTORE_PASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    $env:FILEER_KEYSTORE = $keystore.Replace('\', '/')
    $env:FILEER_KEY_ALIAS = 'fileer'
    $env:JAVA_HOME = $jdk
    Push-Location (Join-Path $repo 'android')
    try {
        & .\gradlew.bat clean assembleRelease bundleRelease
        if ($LASTEXITCODE -ne 0) { throw 'Gradle build failed' }
    } finally { Pop-Location }
} finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    Remove-Item Env:FILEER_KEYSTORE_PASSWORD, Env:FILEER_KEYSTORE, Env:FILEER_KEY_ALIAS -ErrorAction SilentlyContinue
}

$apk = Join-Path $repo 'android\app\build\outputs\apk\release\app-release.apk'
$aab = Join-Path $repo 'android\app\build\outputs\bundle\release\app-release.aab'
if (-not (Test-Path $apk)) { throw "No signed APK at $apk (was the key found?)" }
Copy-Item $apk (Join-Path $repo "release\fileER-$version.apk") -Force
Copy-Item $aab (Join-Path $repo "release\fileER-$version.aab") -Force
& (Join-Path $env:LOCALAPPDATA 'Android\Sdk\build-tools\36.0.0\apksigner.bat') verify --print-certs (Join-Path $repo "release\fileER-$version.apk")
Write-Host "`nDONE: release\fileER-$version.apk and release\fileER-$version.aab" -ForegroundColor Green
Write-Host "Back up $keystore (and its password) somewhere safe: every future update needs it." -ForegroundColor Yellow
