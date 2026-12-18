[Setup]
AppId=dev.luma.luma_agent
AppName=Luma
AppVersion={#Version}
DefaultDirName={localappdata}\Programs\Luma
DefaultGroupName=Luma
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed={#Arch}
OutputBaseFilename=Luma-Windows-{#Arch}-setup
UninstallDisplayIcon={app}\Luma.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Files]
Source: "{#Bundle}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Luma"; Filename: "{app}\Luma.exe"

[Run]
Filename: "{app}\Luma.exe"; Description: "Launch Luma"; Flags: postinstall nowait skipifsilent

