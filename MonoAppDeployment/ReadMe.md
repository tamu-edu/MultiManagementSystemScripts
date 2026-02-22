# MonoAppDeployment ReadMe

## Using the script manually.

1. Download the script and all related files to the device, or navigate to them on a network share or USB.
    1. If folder structure is important, ensure it is preserved.
2. Open a PowerShell window as an administrative user.
3. Navigate to the location the script is stored.
4. To perform an action, run the following commands.
    1. Detection: `.\MonoAppDeployment.ps1` or `.\MonoAppDeployment.ps1 -ScriptType Detection`
    2. Installation: `.\MonoAppDeployment.ps1 -ScriptType Installation`
    3. Uninstallation: `.\MonoAppDeployment.ps1 -ScriptType Uninstallation`
    4. Detection, followed by Installation if missing: `.\MonoAppDeployment.ps1 -ScriptType CombinedInstallation`
    5. Detection, followed by Uninstallation if present: `.\MonoAppDeployment.ps1 -ScriptType CombinedUninstallation`

## Packaging the script in Configuration Manager.

1. Open the Configuration Manager Console.
2. Navigate to the Software Library, Application Management, Applications, and your sub-directory.
3. 

## Packaging the script in Intune.

## Packaging the script in ManageEngine.

1. Log into the ManageEngine admin console.
2. Select Software Deployment.
3. Select Add Package, then Windows.
4. Under Package details:
    1. Provide a Package Name
    2. Select EXE/AppX/MSIExec/MSU
    3. Set License Type based on the license of the app being installed
    4. Select "From Local Computer".
5. Upload the MonoAppDeployment.ps1 and any other files referenced.
    1. If folder structure is important for the deployment, create a .zip file of the folder structure, including the MonoAppDeployment.ps1 script.
6. Provide the installation command in the form of `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\MonoAppDeployment.ps1 -ScriptType CombinedInstallation`.
7. Set any Pre-Deployment or Post-Deployment activities as desired. By default, none should be necessary, the logic of the script is self-contained.
8. Set the uninstallation command in the form of `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\MonoAppDeployment.ps1 -ScriptType CombinedUninstallation`
9. Under Advanced:
    1. Set Exit code to 0
    2. Set Architecture based on the architecture of the app.
    3. Set Maximum Time Limit for Installation based on the desired configuration.
    4. Set the Package Properties as desired.
10. Save the package.
11. Deploy the package as normal.