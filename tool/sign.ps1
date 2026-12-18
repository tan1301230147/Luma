$ErrorActionPreference='Stop'
$dir=Join-Path $PSScriptRoot '../.signing'
if(Test-Path "$dir/luma.p12"){return}
if(Test-Path "$dir/password"){throw 'Restore the missing keystore before building an update.'}
New-Item -ItemType Directory -Force $dir|Out-Null
$account=[System.Security.Principal.WindowsIdentity]::GetCurrent().Name
icacls $dir /inheritance:r /grant:r "${account}:(OI)(CI)F" | Out-Null
if($LASTEXITCODE){throw 'Cannot restrict signing directory'}
$random=New-Object byte[] 32
[System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($random)
[Convert]::ToBase64String($random)|Set-Content -Encoding ascii "$dir/password"
$java=if($env:JAVA_HOME){$env:JAVA_HOME}else{'D:\Tools\Android\Android Studio\jbr'}
& "$java/bin/keytool.exe" -genkeypair -storetype PKCS12 -alias luma -keyalg RSA -keysize 3072 -validity 10000 -dname "CN=Luma Android" -keystore "$dir/luma.p12" -storepass:file "$dir/password"
if($LASTEXITCODE){throw 'Signing key creation failed'}

