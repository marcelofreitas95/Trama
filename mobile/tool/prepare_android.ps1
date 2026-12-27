$ErrorActionPreference = 'Stop'

# sodium_libs 3.4.6+4 can skip its Gradle download when Pub resolves it outside
# the upstream workspace. Verify and unpack the same pinned artifact up front.
$project = Split-Path -Parent $PSScriptRoot
$configPath = Join-Path $project '.dart_tool/package_config.json'
$config = Get-Content -Raw -LiteralPath $configPath | ConvertFrom-Json
$entry = $config.packages | Where-Object name -EQ 'sodium_libs'
if (-not $entry) { throw 'Execute flutter pub get antes de preparar o Android.' }

$package = ([Uri]::new([Uri]::new($configPath), $entry.rootUri)).LocalPath
$artifact = 'libsodium-1.0.20-android.zip'
$descriptor = Join-Path $package "android/libsodium/$artifact"
$url = (Get-Content -Raw -LiteralPath "$descriptor.url").Trim()
$expected = ((Get-Content -Raw -LiteralPath "$descriptor.sha512").Trim() -split '\s+')[0]
$build = Join-Path $project 'build'
$archive = Join-Path $build $artifact
$libraries = Join-Path $package 'android/src/main/jniLibs'

New-Item -ItemType Directory -Force -Path $build | Out-Null
if (-not (Test-Path -LiteralPath $archive)) {
    Invoke-WebRequest -Uri $url -OutFile "$archive.download"
    if ((Get-FileHash -Algorithm SHA512 -LiteralPath "$archive.download").Hash -ne $expected) {
        throw 'O download do Libsodium não corresponde ao SHA-512 publicado.'
    }
    Move-Item -LiteralPath "$archive.download" -Destination $archive -Force
}
if ((Get-FileHash -Algorithm SHA512 -LiteralPath $archive).Hash -ne $expected) {
    throw "SHA-512 incorreto. Remova '$archive' e tente novamente."
}

Expand-Archive -LiteralPath $archive -DestinationPath $libraries -Force
foreach ($abi in @('arm64-v8a', 'armeabi-v7a', 'x86_64')) {
    if (-not (Test-Path -LiteralPath (Join-Path $libraries "$abi/libsodium.so"))) {
        throw "Biblioteca Android ausente para $abi."
    }
}
Write-Output 'Libsodium verificado e preparado para Android.'
