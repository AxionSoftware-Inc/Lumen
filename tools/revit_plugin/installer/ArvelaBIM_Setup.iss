; Arvela BIM Connector for Autodesk Revit
; Inno Setup Installer Script (Creates ArvelaBIM_Setup_v1.1.0.exe)
; Supports: Autodesk Revit 2021, 2022, 2023, 2024, 2025, 2026

#define MyAppName "Arvela BIM Connector for Revit"
#define MyAppVersion "1.1.0"
#define MyAppPublisher "Arvela BIM Systems"
#define MyAppURL "https://arvelabim.com"

[Setup]
AppId={{A8693741-5763-4C21-BD33-5A599D2D4972}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}
DefaultDirName={userappdata}\Autodesk\ApplicationPlugins\ArvelaBIM.bundle
DisableDirPage=yes
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
OutputDir=..\releases
OutputBaseFilename=ArvelaBIM_Setup_v{#MyAppVersion}
Compression=lzma2/ultra64
SolidCompression=yes
ArchitecturesInstallIn64BitMode=x64
PrivilegesRequired=lowest
WizardStyle=modern
SetupIconFile=..\ArvelaBIM.bundle\Contents\Resources\arvela_logo_32.png
UninstallDisplayIcon={app}\Contents\Resources\arvela_logo_32.png
CloseApplications=yes
CloseApplicationsFilter=Revit.exe

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "..\ArvelaBIM.bundle\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Uninstall {#MyAppName}"; Filename: "{uninstallexe}"

[Messages]
FinishedHeadingLabel=Arvela BIM Connector o'rnatildi!
FinishedLabel=Tabriklaymiz! Arvela BIM Revit plagini muvaffaqiyatli o'rnatildi.%n%nEndi Autodesk Revit dasturini oching. Yuqori tasmada (Ribbon) 'Arvela BIM' yangi paneli paydo bo'ladi.

[Code]
function InitializeSetup(): Boolean;
var
  ErrorCode: Integer;
begin
  Result := True;
end;
