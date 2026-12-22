#ifndef MyAppVersion
  #define MyAppVersion "1.1.0"
#endif

#ifndef MyTag
  #define MyTag "v" + MyAppVersion
#endif

[Setup]
AppId={{B23BE88D-0BD1-4BD8-9CC1-CD987598442B}
AppName=JT808Simulator
AppVersion={#MyAppVersion}
AppVerName=JT808Simulator {#MyAppVersion}
DefaultDirName={autopf}\JT808Simulator
DefaultGroupName=JT808Simulator
OutputDir=..\dist
OutputBaseFilename=JT808Simulator-{#MyTag}-windows-x64-setup
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\JT808Simulator.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesInstallIn64BitMode=x64compatible
LicenseFile=..\LICENSE

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional icons:"; Flags: unchecked

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\JT808Simulator"; Filename: "{app}\JT808Simulator.exe"
Name: "{autodesktop}\JT808Simulator"; Filename: "{app}\JT808Simulator.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\JT808Simulator.exe"; Description: "Launch JT808Simulator"; Flags: nowait postinstall skipifsilent
