<#
.SYNOPSIS
Detects, installs, and uninstalls an application across multiple managment systems.

.DESCRIPTION
In detection mode, the script detects whether the application is installed.
In installation mode, the script installs the application.
In uninstallation mode, the script removes the application.

.PARAMETER ScriptType
This parameter determines whether the script runs the detection method, installation method, or uninstallation method, or a combination of detection and un/installation.

.PARAMETER ManagementSystem
This parameter determines which management system logic is used to translate the output of the detection, installation, and uninstallation methods.

.PARAMETER Discard
This parameter exists to accept unexpected data passed positionally. It is cast to null immediately after being accepted.

.EXAMPLE
PS> .\MonoAppDeployment.ps1 -ScriptType Detection -ManagementSystem None
PS> .\Detect-MonoAppDeployment.ps1

.EXAMPLE
PS> .\MonoAppDeployment.ps1 -ScriptType Installation -ManagementSystem None
PS> .\Install-MonoAppDeployment.ps1

.EXAMPLE
PS> .\MonoAppDeployment.ps1 -ScriptType Uninstallation -ManagementSystem None
PS> .\Uninstallation-MonoAppDeployment.ps1

.EXAMPLE
PS> .\MonoAppDeployment.ps1 -ScriptType CombinedInstallation -ManagementSystem None
PS> .\CombinedInstallation-MonoAppDeployment.ps1

.EXAMPLE
PS> .\MonoAppDeployment.ps1 -ScriptType CombinedUninstallation -ManagementSystem None
PS> .\CombinedUninstallation-MonoAppDeployment.ps1

.NOTES
Installer:
    Version: 0.0.0
    Author: <Your Name Here>
MonoAppDeployment Template:
    Version: 0.5.2
    Author: Unified Endpoint Management, Technology Services, Texas A&M University
#>

[CmdletBinding(PositionalBinding=$false)]

#region Global parameters
# Use if the management tool allows you to specify the command line invokation or arguments for the script, e.g. ManageEngine EndpointCentral.
param (
    [parameter(Mandatory = $false, HelpMessage = "Set whether the script should operate as a detection script (default), un/installation script, or perform both functions.")]
	[ValidateSet("Detection","Installation","Uninstallation","CombinedInstallation","CombinedUninstallation")]
    [string]$ScriptType = "Detection",

    [parameter(Mandatory = $false, HelpMessage = "Set the script to operate as-if run from a specific management system. Defaults to None")]
	[ValidateSet("None","MECM","Intune","ManageEngine")]
    [string]$ManagementSystem = "None",

    [parameter(Mandatory = $false, HelpMessage = "Accepts unintentional parameters passed positionally.", Position = 1, ValueFromRemainingArguments)]
    $Discard
)
#endregion Global parameters

Begin {
    #region Hard-coded parameter values

    # Only use/uncomment if the management tool does not allow you to specify the command line invocation and does not preserve the script name, e.g. SCCM/MECM. #>
    # $ScriptType = "Detection"
    # $ManagementSystem = "MECM"

    #endregion Hard-coded parameter values

    #region Script Variables

    $TempLogFile = New-TemporaryFile
    $LogFile = $TempLogFile
    $ApplicationName = ""
    $ScriptName = "MonoAppDeployment.ps1"
    $Discard = $null
    $InstallerExitCode = $null

    # Set $ScriptName fallback
    if ($null -eq $ScriptName) {$ScriptName = Split-Path $PSCommandPath -Leaf}

    #endregion Script Variables

    #region Common function definitions

    function Write-CCMLog {
        # Taken from Write-Log at https://janikvonrotz.ch/2017/10/26/powershell-logging-in-cmtrace-format/

        [CmdletBinding()]
        Param(
            [parameter(Mandatory=$true)]
            [String]$Path,

            [parameter(Mandatory=$true)]
            [String]$Message,

            [parameter(Mandatory=$true)]
            [String]$Component,

            [Parameter(Mandatory=$true)]
            [ValidateSet("Info", "Warning", "Error")]
            [String]$Type
        )

        switch ($Type) {
            "Info" { [int]$Type = 1 ; Write-Verbose $Message }
            "Warning" { [int]$Type = 2 ; Write-Verbose $Message}
            "Error" { [int]$Type = 3 ; Write-Error $Message -ErrorAction Continue}
        }

        # Create a log entry
        $Content = "<![LOG[$Message]LOG]!>" +`
            "<time=`"$(Get-Date -Format "HH:mm:ss.ffffff")`" " +`
            "date=`"$(Get-Date -Format "M-d-yyyy")`" " +`
            "component=`"$Component`" " +`
            "context=`"$([System.Security.Principal.WindowsIdentity]::GetCurrent().Name)`" " +`
            "type=`"$Type`" " +`
            "thread=`"$([Threading.Thread]::CurrentThread.ManagedThreadId)`" " +`
            "file=`"`">"

        ### Addition to test for log file parent directory.
        #if ( -not (Test-Path (Split-Path -Path $Path -Parent) -PathType Container)) {
        #    # Create directory if missing
        #    New-Item -Path $(Split-Path -Path (Split-Path -Path $Path -Parent) -Parent) -Name (Split-Path -Path (Split-Path -Path $Path -Parent) -Leaf) -ItemType Directory -Force
        #}

        # Write the line to the log file
        ## Modified to use .Net StreamWriter to avoid issues with read-lock when using add-content and viewing logs, based on https://github.com/matbe/PowerShell/blob/master/Other/Template-Logging.ps1
        $LogStream = [System.IO.StreamWriter]::new($Path, $true, ([System.Text.Utf8Encoding]::new()))
        $LogStream.WriteLine("$Content")
        $LogStream.Close()

        ## Addition for log rotation
        if ((Get-Item -Path $Path).Length/1MB -gt 1){
            $PathNoExtension = Join-Path -Path (Split-Path $Path -Parent) -ChildPath ([System.IO.Path]::GetFileNameWithoutExtension($Path))
            $Extension = [System.IO.Path]::GetExtension($Path)
            $suffix = "$(Get-Date -Format "yyyyMMdd-HHmmss")"
            # Remove any existing log files.
            remove-item -Path "$PathNoExtension-*"
            Move-Item -Path $Path -Destination "$PathNoExtension-$Suffix$Extension" -Force
        }
    }

    function Move-CCMLog {
        # Moves content from one log file to another, allowing use of temporary log files.
        Param(
              [parameter(Mandatory=$true)]
             [String]$Path,

             [parameter(Mandatory=$true)]
             [String]$Destination
        )

        Write-CCMLog -Path $Path -Message "Moving logs from $Path to $Destination." -Component $MyInvocation.MyCommand.Name -Type Info
        Try {
            # Create the destination file if it doesn't exist
            if (-not (Test-Path -Path $Destination)) {

                Write-CCMLog -Path $LogFile -Message "Testing for existence of parent directory $(Split-Path -Path $Destination -Parent)." -Component $MyInvocation.MyCommand.Name -Type Info
                if ( -not (Test-Path -Path (Split-Path -Path $Destination -Parent) -PathType Container)) {
                    Write-CCMLog -Path $LogFile -Message "Parent directory doesn't exist, creating parent directory." -Component $MyInvocation.MyCommand.Name -Type Info
                    [void](New-Item -Path (Split-Path -Path (Split-Path -Path $Destination -Parent) -Parent) -Name (Split-Path -Path (Split-Path -Path $Destination -Parent) -Leaf) -ItemType Directory -Force)
                    Write-CCMLog -Path $LogFile -Message "Parent directory created." -Component $MyInvocation.MyCommand.Name -Type Info
                }

                New-Item -Path $Destination -ItemType File -Force | Out-Null
            }
            # Read the contents of both files and write them to the destination file.
            $LogContents = (Get-Content $Destination, $Path)
            Set-Content -Path $Destination -Value $LogContents
            Write-CCMLog -Path $Destination -Message "Logs successfully moved, removing $Path." -Component $MyInvocation.MyCommand.Name -Type Info
            # Remove the temporary log file
            Remove-Item $Path -Force
        } catch {
            Write-CCMLog -Path $Path -Message "Failed moving logs to $Destination." -Component $MyInvocation.MyCommand.Name -Type Error
        }
    }

    function Get-UninstallString {
        param (
            [string]$DisplayName = "" # Default to an empty string.
        )

        Write-CCMLog -Path $LogFile -Message "Attempting to locate uninstall string for $DisplayName." -Component $MyInvocation.MyCommand.Name -Type Info

        $Apps = Get-ItemProperty "HKLM:\SOFTWARE\Wow6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*","HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*"
        $App = $Apps | Where-Object { $_.DisplayName -like $DisplayName }

        if ($App) {
            $UninstallString = $App.UninstallString -replace '/I','/X'
            Write-CCMLog -Path $LogFile -Message "Uninstall string found: $uninstallString." -Component $MyInvocation.MyCommand.Name -Type Info
            return $UninstallString
        }
        else {
            Write-CCMLog -Path $LogFile -Message "No uninstall string found for the specified DisplayName." -Component $MyInvocation.MyCommand.Name -Type Info
            return $null # Return nothing.
        }
    }

    function Determine-Architecture {

        # Detect the processor architecture of the device running the script.
        switch ((Get-CimInstance -ClassName Win32_Processor).Architecture) {
            0 { $ProcessorArchitecture = "x86" }
            1 { $ProcessorArchitecture = "MIPS" }
            2 { $ProcessorArchitecture = "Alpha" }
            3 { $ProcessorArchitecture = "PowerPC" }
            5 { $ProcessorArchitecture = "ARM" }
            6 { $ProcessorArchitecture = "ia64" }
            9 { $ProcessorArchitecture = "x64" }
            12 { $ProcessorArchitecture = "ARM64" }
            Default {$ProcessorArchitecture = "Unknown"}
        }

        Write-CCMLog -Path $LogFile -Message "Detected ProcessorArchitecture: $ProcessorArchitecture." -Component $MyInvocation.MyCommand.Name -Type Info

        # Detect the operating system architecture of the device running the script.
        switch ((Get-CimInstance -ClassName Win32_Processor).AddressWidth) {
            32 { $OSArchitecture = "32-bit" }
            64 { $OSArchitecture = "64-bit" }
            Default {$OSArchitecture = "Unknown"}
        }

        Write-CCMLog -Path $LogFile -Message "Detected OSArchitecture: $OSArchitecture." -Component $MyInvocation.MyCommand.Name -Type Info

        # Return a custom object covering both the processor and OS architectures.
        return [PSCustomObject]@{
            ProcessorArchitecture = $ProcessorArchitecture
            OSArchitecture = $OSArchitecture
        }
    }

    function Determine-ScriptVersion {
        # Return a custom object covering both the Installer/app-specific logic and the template logic versions.

        return [PSCustomObject]@{
            InstallerVersion = (((Get-Help $PSCommandPath -Full).alertset.alert.text | Select-String -Pattern "(?<=Installer:\s*Version:\s)[0-9\.]*").Matches.Value)
            TemplateVersion = (((Get-Help $PSCommandPath -Full).alertset.alert.text | Select-String -Pattern "(?<=Template:\s*Version:\s)[0-9\.]*").Matches.Value)
        }
    }

    function Determine-ManagementSystem{
        # Detect the management system calling the script.

        # If $ManagementSystem is "None", check whether the script path matches the known paths for any configured management sytems."
        if ($ManagementSystem -eq "None") {
            Write-CCMLog -Path $LogFile -Message 'Defaulted to ManagementSystem "None", checking for known management systems.' -Component $MyInvocation.MyCommand.Name -Type Info
            Write-CCMLog -Path $LogFile -Message "Running from $PSCommandPath." -Component $MyInvocation.MyCommand.Name -Type Info
            Write-CCMLog -Path $LogFile -Message "Parent is $(Split-Path $PSCommandPath -Parent)." -Component $MyInvocation.MyCommand.Name -Type Info
            switch -Wildcard (Split-Path $PSCommandPath -Parent) {
                "*Intune*" {$ManagementSystem = "Intune"}
                "*\IMECache\*" {$ManagementSystem = "Intune"}
                "*\CCM\*" {$ManagementSystem = "MECM"}
                "*\ccmcache\*" {$ManagementSystem = "MECM"}
                "*\UEMS_Agent\*" {$ManagementSystem = "ManageEngine"}
                Default {$ManagementSystem = "None" ; if ($script:VerbosePreference -ne "Continue")
                    {$script:VerbosePreference = "Continue"
                    Write-CCMLog -Path $LogFile -Message "Enabling Verbose output, see log file for suppressed output before this line." -Component $MyInvocation.MyCommand.Name -Type Info }
                }
            }
        }
        Write-CCMLog -Path $LogFile -Message "Detected ManagementSystem: $ManagementSystem." -Component $MyInvocation.MyCommand.Name -Type Info
        return $ManagementSystem
    }

    function Determine-ScriptType{
        # Detect whether the script is being run as a detection script, un/installation script, or combined.

        # If $ScriptType is "Detection", check whether the script path indicates it should be run as a different type.
        if ($ScriptType -eq "Detection") {
            Write-CCMLog -Path $LogFile -Message 'Defaulted to ScriptType "Detection", checking for alternative specifications of script type.' -Component $MyInvocation.MyCommand.Name -Type Info
            switch -Wildcard (Split-Path $PSCommandPath -Leaf) {
                "Detect*" {$ScriptType = "Detection"}
                "Install*" {$ScriptType = "Installation"}
                "Uninstall*" {$ScriptType = "Uninstallation"}
                "CombinedInstall*" {$ScriptType = "CombinedInstallation"}
                "CombinedUninstall*" {$ScriptType = "CombinedUninstallation"}
            }
        }
        Write-CCMLog -Path $LogFile -Message "Detected ScriptType: $ScriptType." -Component $MyInvocation.MyCommand.Name -Type Info
        return $ScriptType
    }

    #endregion
}

Process {
    #region App-specific function definitions

    function Detect-Application {

        Process {
            # Create ActualDetection variable and set to 1939.
            $ActualDetection = [int]1939
            Write-CCMLog -Path $LogFile -Message "ActualDetection initialized to $ActualDetection." -Component $MyInvocation.MyCommand.Name -Type Info

            # Call the detection logic within a scriptblock, so that any output can be suppressed by piping to Out-Null (output other than the return causes errors in MECM)
            Try {
                $OriginalErrorActionPreference = $ErrorActionPreference
                Write-CCMLog -Path $LogFile -Message "Current ErrorActionPreference $OriginalErrorActionPreference saved as OrignalErrorActionPreference." -Component $MyInvocation.MyCommand.Name -Type Info

                $ErrorActionPreference = 'Stop'
                Write-CCMLog -Path $LogFile -Message "ErrorActionPreference updated to $ErrorActionPreference." -Component $MyInvocation.MyCommand.Name -Type Info
                <###########################################################################################################################
                Include Detection Logic below this line
                ############################################################################################################################>

                # Create ExpectedDetection and set it to the value indicating a successful detection.
                $ExpectedDetection = $true
                Write-CCMLog -Path $LogFile -Message "ExpectedDetection set to $ExpectedDetection, successful detection should return this result." -Component $MyInvocation.MyCommand.Name -Type Info

                # Perform the detection, set ActualDetection to the value indicating whether the condition was actually detected.
                $ActualDetection
                Write-CCMLog -Path $LogFile -Message "Detection method run, ActualDetection updated to $ActualDetection." -Component $MyInvocation.MyCommand.Name -Type Info

                <###########################################################################################################################
                Include Detection Logic above this line
                ############################################################################################################################>
                if ($ActualDetection -eq $ExpectedDetection) {
                    $DetectionResult = "True"
                } else {
                    $DetectionResult = "False"
                }
                Write-CCMLog -Path $LogFile -Message "Evaluated DetectionResult by comparing expected and actual values, result: $DetectionResult." -Component $MyInvocation.MyCommand.Name -Type Info
                $ErrorActionPreference = $OriginalErrorActionPreference
                Write-CCMLog -Path $LogFile -Message "ErrorActionPreference restored to $OriginalErrorActionPreference." -Component $MyInvocation.MyCommand.Name -Type Info
            } catch {
                $ErrorActionPreference = $OriginalErrorActionPreference
                Write-CCMLog -Path $LogFile -Message "ErrorActionPreference restored to $OriginalErrorActionPreference." -Component $MyInvocation.MyCommand.Name -Type Info
                $DetectionResult = "Error"
                Write-CCMLog -Path $LogFile -Message "Error determining DetectionResult." -Component $MyInvocation.MyCommand.Name -Type Error
            }

            # Return the value of $DetectionResult, to be interpreted to ManagementSystem-specific logic.
            return $DetectionResult
        }
    }

    function Install-Application {
        Begin {
                <###########################################################################################################################
                Include any supplementary install functions below this line
                ############################################################################################################################>

                <###########################################################################################################################
                Include any supplementary install functions above this line
                ############################################################################################################################>
        }

        Process {
            # Call the installation logic within a scriptblock, so that any output can be suppressed by piping to Out-Null (output other than the return causes errors in MECM)
            try {
                $OriginalErrorActionPreference = $ErrorActionPreference
                Write-CCMLog -Path $LogFile -Message "Current ErrorActionPreference $OriginalErrorActionPreference saved as OrignalErrorActionPreference." -Component $MyInvocation.MyCommand.Name -Type Info

                $ErrorActionPreference = 'Stop'
                Write-CCMLog -Path $LogFile -Message "ErrorActionPreference updated to $ErrorActionPreference." -Component $MyInvocation.MyCommand.Name -Type Info
                <###########################################################################################################################
                Include Installation Logic below this line
                ############################################################################################################################>

                # Perform the installation.

                # Set the script-level value for InstallerExitCode intentionally, or allow it to be set by the fallback.
                $script:InstallerExitCode = $LASTEXITCODE

                <###########################################################################################################################
                Include Installation Logic above this line, do not modify logic below this line
                ############################################################################################################################>
                # Set $InstallerExitCode fallback
                if ($null -eq $script:InstallerExitCode) {$script:InstallerExitCode = $LASTEXITCODE}

                $ErrorActionPreference = $OriginalErrorActionPreference
                Write-CCMLog -Path $LogFile -Message "ErrorActionPreference restored to $OriginalErrorActionPreference." -Component $MyInvocation.MyCommand.Name -Type Info
            } catch {
                if ($null -eq $script:InstallerExitCode) {$script:InstallerExitCode = $LASTEXITCODE}
                $ErrorActionPreference = $OriginalErrorActionPreference
                Write-CCMLog -Path $LogFile -Message "ErrorActionPreference restored to $OriginalErrorActionPreference." -Component $MyInvocation.MyCommand.Name -Type Info
                Write-CCMLog -Path $LogFile -Message "Error encountered in installation, $($_.Exception.Message)." -Component $MyInvocation.MyCommand.Name -Type Error
                return "Error: $($_.Exception.Message)"
            }
        }

    }

    function Uninstall-Application {
        Begin {
            <###########################################################################################################################
            Include any supplementary uninstall functions below this line
            ############################################################################################################################>

            <###########################################################################################################################
            Include any supplementary uninstall functions above this line
            ############################################################################################################################>
        }

        Process {
            # Call the uninstallation logic within a scriptblock, so that any output can be suppressed by piping to Out-Null (output other than the return causes errors in MECM)
            try {
                $OriginalErrorActionPreference = $ErrorActionPreference
                Write-CCMLog -Path $LogFile -Message "Current ErrorActionPreference $OriginalErrorActionPreference saved as OrignalErrorActionPreference." -Component $MyInvocation.MyCommand.Name -Type Info

                $ErrorActionPreference = 'Stop'
                Write-CCMLog -Path $LogFile -Message "ErrorActionPreference updated to $ErrorActionPreference." -Component $MyInvocation.MyCommand.Name -Type Info
                <###########################################################################################################################
                Include Uninstallation Logic below this line
                ############################################################################################################################>

                # Perform the uninstallation.

                # Set the script-level value for InstallerExitCode intentionally, or allow it to be set by the fallback.

                <###########################################################################################################################
                Include Uninstallation Logic above this line, do not modify logic below this line
                ############################################################################################################################>
                # Set $InstallerExitCode fallback
                if ($null -eq $script:InstallerExitCode) {$script:InstallerExitCode = $LASTEXITCODE}

                $ErrorActionPreference = $OriginalErrorActionPreference
                Write-CCMLog -Path $LogFile -Message "ErrorActionPreference restored to $OriginalErrorActionPreference." -Component $MyInvocation.MyCommand.Name -Type Info
            } catch {
                $ErrorActionPreference = $OriginalErrorActionPreference
                Write-CCMLog -Path $LogFile -Message "ErrorActionPreference restored to $OriginalErrorActionPreference." -Component $MyInvocation.MyCommand.Name -Type Info
                Write-CCMLog -Path $LogFile -Message "Error encountered in installation, $($_.Exception.Message)." -Component $MyInvocation.MyCommand.Name -Type Error
                return "Error: $($_.Exception.Message)"
            }
        }

    }

    #endregion App-specific function definitions
}

End {
    #region System-specific function definitions

    function Invoke-MECMLogic{

        Write-CCMLog -Path $LogFile -Message "Invoking logic for $ManagementSystem." -Component $MyInvocation.MyCommand.Name -Type Info

        # Move log file from temporary path to ManagementSystem-specific path.
        $NewLogFile = "$($env:WinDir)\CCM\Logs\TAMU\$ApplicationName\$ScriptName.log"
        Move-CCMLog -Path $LogFile -Destination $NewLogFile
        $script:LogFile = $NewLogFile

        # Use switch based on $ScriptType to determine which logic to invoke
        Write-CCMLog -Path $LogFile -Message "Invoking logic for $ScriptType." -Component $MyInvocation.MyCommand.Name -Type Info
        switch ($ScriptType) {

            "Detection" {
                # For MECM, we need to exit with code 0, and presence of data on STDOUT and/or STDERR determines detection status.
                # For reference, see https://learn.microsoft.com/en-us/intune/configmgr/apps/deploy-use/create-applications#zero-exit-code
                # Set $Detected once so we can reuse the output without calling the method multiple times.
                $Detected = Detect-Application

                # Write the output to log.
                Write-CCMLog -Path $LogFile -Message "Detection succeeded: $Detected." -Component $MyInvocation.MyCommand.Name -Type Info

                # Exit early with appropriate values.
                switch ($Detected) {
                    "True" {
                        Write-Output "$Detected."
                        Write-CCMLog -Path $LogFile -Message "Script exiting early per MECM logic." -Component $MyInvocation.MyCommand.Name -Type Info
                        exit 0
                    }
                    "False" {
                        Write-CCMLog -Path $LogFile -Message "Script exiting early per MECM logic." -Component $MyInvocation.MyCommand.Name -Type Info
                        exit 0
                    }
                    "Error" {
                        Write-Error "$Detected."
                        Write-CCMLog -Path $LogFile -Message "Script exiting early per MECM logic." -Component $MyInvocation.MyCommand.Name -Type Info
                        exit 0
                    }
                }
            }

            "Installation" {
                # Set $Installed once so we can reuse the output without calling the method multiple times.
                $Installed = Install-Application

                # Write the output to host and log it.
                Write-CCMLog -Path $LogFile -Message "Install attempted and returned: $Installed with exit code $script:InstallerExitCode." -Component $MyInvocation.MyCommand.Name -Type Info

                # For MECM we want to exit with the exit code returned by Install-Application
                if ($Installed -eq "Error") {
                    Write-CCMLog -Path $LogFile -Message "Exiting due to error." -Component $MyInvocation.MyCommand.Name -Type Info
                    throw "Error encountered in installation, please check $LogFile for more details."
                }

                Write-CCMLog -Path $LogFile -Message "Script exiting early per MECM logic." -Component $MyInvocation.MyCommand.Name -Type Info
                exit $script:InstallerExitCode
            }

            "Uninstallation" {
                # Set $Installed once so we can reuse the output without calling the method multiple times.
                $Installed = Uninstall-Application

                # Write the output to host and log it.
                Write-CCMLog -Path $LogFile -Message "Uninstall attempted and returned: $Installed." -Component $MyInvocation.MyCommand.Name -Type Info

                if ($Installed -eq "Error") {
                    Write-CCMLog -Path $LogFile -Message "Exiting due to error." -Component $MyInvocation.MyCommand.Name -Type Info
                    throw "Error encountered in installation, please check $LogFile for more details."
                }

                Write-CCMLog -Path $LogFile -Message "Script exiting early per MECM logic." -Component $MyInvocation.MyCommand.Name -Type Info
                # For MECM we want to validate uninstall success by reusing the detection script, then exit with either a retry or the exit code returned by Uninstall-Application.
                if ((Detect-Application) -eq $true) {exit 1618}
                else { exit $script:InstallerExitCode}
            }

            "CombinedInstallation" {
                # Stub, this method is not currently implemented for MECM.
                Write-CCMLog -Path $LogFile -Message "CombinedInstallation is not currently implemented for MECM. Exiting." -Component $MyInvocation.MyCommand.Name -Type Error
                exit -1
            }

            "CombinedUninstallation" {
                # Stub, this method is not currently implemented for MECM.
                Write-CCMLog -Path $LogFile -Message "CombinedUninstallation is not currently implemented for MECM. Exiting." -Component $MyInvocation.MyCommand.Name -Type Error
                exit -1
            }
        }

    }
    function Invoke-ManageEngineLogic{

        Write-CCMLog -Path $LogFile -Message "Invoking logic for $ManagementSystem." -Component $MyInvocation.MyCommand.Name -Type Info

        # Move log file from temporary path to ManagementSystem-specific path.
        $NewLogFile = "$(${env:ProgramFiles(x86)})\ManageEngine\UEMS_Agent\logs\TAMU\$ApplicationName\$ScriptName.log"
        Move-CCMLog -Path $LogFile -Destination $NewLogFile
        $script:LogFile = $NewLogFile

        # Use switch based on $ScriptType to determine which logic to invoke
        Write-CCMLog -Path $LogFile -Message "Invoking logic for $ScriptType." -Component $MyInvocation.MyCommand.Name -Type Info
        switch ($ScriptType) {

            "Detection" {
                # ManageEngine does not support the concept of detection followed by remediation/deployment.
                # Detection script type is preserved to allow a "monitoring only" app deployment.
                # ManageEngine defaults to expecting 0 as a successful run, and all other exit codes as errors.
                # Set $Detected once so we can reuse the output without calling the method multiple times.
                $Detected = Detect-Application

                # Log the output.
                Write-CCMLog -Path $LogFile -Message "Detection succeeded: $Detected." -Component $MyInvocation.MyCommand.Name -Type Info

                # Exit early with appropriate values if not detected.
                switch ($Detected) {
                    "False" {
                        Write-CCMLog -Path $LogFile -Message "Script exiting early per ManageEngine logic." -Component $MyInvocation.MyCommand.Name -Type Info
                        exit 1
                    }
                    "Error" {
                        Write-CCMLog -Path $LogFile -Message "Script exiting early per ManageEngine logic." -Component $MyInvocation.MyCommand.Name -Type Info
                        exit -1
                    }
                }
            }

            "Installation" {
                # Stub, this method is not currently implemented for ManageEngine, use CombinedInstallation.
                Write-CCMLog -Path $LogFile -Message "Installation only is not currently implemented for ManageEngine. Exiting." -Component $MyInvocation.MyCommand.Name -Type Error
                exit -1
            }

            "Uninstallation" {
                # Stub, this method is not currently implemented for ManageEngine, use CombinedUninstallation.
                Write-CCMLog -Path $LogFile -Message "CombinedUninstallation is not currently implemented for ManageEngine. Exiting." -Component $MyInvocation.MyCommand.Name -Type Error
                exit -1
            }

            "CombinedInstallation" {
                # For this logic we want to run the detection script, attempt installation if necessary, and then rerun the detection script.
                # ManageEngine defaults to expecting 0 as a successful run, and all other exit codes as errors.
                # Set $Detected once so we can reuse the output without calling the method multiple times.
                $Detected = Detect-Application

                # Write the output to host and log it.
                Write-CCMLog -Path $LogFile -Message "Detection succeeded: $Detected." -Component $MyInvocation.MyCommand.Name -Type Info

                # Test whether the application was detected.
                if ($Detected -ne $true) {
                    # Set $Installed once so we can reuse the output without calling the method multiple times.
                    $Installed = Install-Application

                    # Log the output.
                    Write-CCMLog -Path $LogFile -Message "Install attempted and returned: $Installed with exit code $script:InstallerExitCode." -Component $MyInvocation.MyCommand.Name -Type Info

                    # For ManageEngine we want to rerun the detection script after attempting remediation, and use that to determine success.
                    # Set $Detected once so we can reuse the output without calling the method multiple times.
                    $Detected = Detect-Application

                    # Log the output.
                    Write-CCMLog -Path $LogFile -Message "Detection succeeded: $Detected." -Component $MyInvocation.MyCommand.Name -Type Info

                    # Exit early with appropriate values if not detected.
                    switch ($Detected) {
                        "False" {
                            Write-CCMLog -Path $LogFile -Message "Script exiting early per ManageEngine logic." -Component $MyInvocation.MyCommand.Name -Type Info
                            exit 1
                        }
                        "Error" {
                            Write-CCMLog -Path $LogFile -Message "Script exiting early per ManageEngine logic." -Component $MyInvocation.MyCommand.Name -Type Info
                            exit -1
                        }
                    }
                }
            }

            "CombinedUninstallation" {
                # For this logic we want to run the detection script, attempt uninstallation if necessary, and then rerun the detection script.
                # ManageEngine defaults to expecting 0 as a successful run, and all other exit codes as errors.
                # Set $Detected once so we can reuse the output without calling the method multiple times.
                $Detected = Detect-Application

                # Write the output to host and log it.
                Write-CCMLog -Path $LogFile -Message "Detection succeeded: $Detected." -Component $MyInvocation.MyCommand.Name -Type Info

                # Test whether the application was detected.
                if ($Detected -eq $true) {
                    # Set $Installed once so we can reuse the output without calling the method multiple times.
                    $Installed = Uninstall-Application

                    # Log the output.
                    Write-CCMLog -Path $LogFile -Message "Uninstall attempted and returned: $Installed with exit code $script:InstallerExitCode." -Component $MyInvocation.MyCommand.Name -Type Info

                    # For ManageEngine we want to rerun the detection script after attempting remediation, and use that to determine success.
                    # Set $Detected once so we can reuse the output without calling the method multiple times.
                    $Detected = Detect-Application

                    # Log the output.
                    Write-CCMLog -Path $LogFile -Message "Detection succeeded: $Detected." -Component $MyInvocation.MyCommand.Name -Type Info

                    # Exit early with appropriate values if detected.
                    if ($Detected -eq $true) {
                        Write-CCMLog -Path $LogFile -Message "Script exiting early per ManageEngine logic." -Component $MyInvocation.MyCommand.Name -Type Info
                            exit 1
                    }
                }
            }
        }
    }

    function Invoke-IntuneLogic{
        Write-CCMLog -Path $LogFile -Message "Invoking logic for $ManagementSystem." -Component $MyInvocation.MyCommand.Name -Type Info

        # Move log file from temporary path to ManagementSystem-specific path.
        $NewLogFile = "$($env:WinDir)\CCM\Logs\TAMU\$ApplicationName\$ScriptName.log"
        Move-CCMLog -Path $LogFile -Destination $NewLogFile
        $script:LogFile = $NewLogFile

                # Use switch based on $ScriptType to determine which logic to invoke
        Write-CCMLog -Path $LogFile -Message "Invoking logic for $ScriptType." -Component $MyInvocation.MyCommand.Name -Type Info
        switch ($ScriptType) {

            "Detection" {
                # For Intune, we need to exit with exit code 0 and output to STDOUT if the detection succeeds to skip installation. All non-zero exit codes or empty STDOUT trigger installation.
                # Set $Detected once so we can reuse the output without calling the method multiple times.
                $Detected = Detect-Application

               # Write output to log.
                Write-CCMLog -Path $LogFile -Message "Detection succeeded: $Detected." -Component $MyInvocation.MyCommand.Name -Type Info
                switch ($Detected) {
                    "True" {
                        Write-Output "Detected"
                        Write-CCMLog -Path $LogFile -Message "Exiting early per Intune logic." -Component $MyInvocation.MyCommand.Name -Type Info
                        exit 0
                    }
                    "False" {
                        Write-Output "Not Detected"
                        Write-CCMLog -Path $LogFile -Message "Exiting early per Intune logic." -Component $MyInvocation.MyCommand.Name -Type Info
                        exit 1
                    }
                    "Error" {
                        Write-Error "Error"
                        Write-CCMLog -Path $LogFile -Message "Error encountered in detection method." -Component $MyInvocation.MyCommand.Name -Type Error
                        Write-CCMLog -Path $LogFile -Message "Exiting early per Intune logic." -Component $MyInvocation.MyCommand.Name -Type Info
                        exit 2
                    }
                }
            }
            "Installation" {
                # Set $Installed once so we can reuse the output without calling the method multiple times.
                $Installed = Install-Application

                # Write the output to host and log it.
                Write-CCMLog -Path $LogFile -Message "Install attempted and returned: $Installed with exit code $script:InstallerExitCode." -Component $MyInvocation.MyCommand.Name -Type Info

                # For Intune we want to exit with the exit code returned by Install-Application
                if ($Installed -eq "Error") {
                    Write-CCMLog -Path $LogFile -Message "Exiting due to error." -Component $MyInvocation.MyCommand.Name -Type Info
                    throw "Error encountered in installation, please check $LogFile for more details."
                }

                Write-CCMLog -Path $LogFile -Message "Script exiting early per Intune logic." -Component $MyInvocation.MyCommand.Name -Type Info
                exit $script:InstallerExitCode
            }

            "Uninstallation" {
                # Set $Installed once so we can reuse the output without calling the method multiple times.
                $Installed = Uninstall-Application

                # Write the output to host and log it.
                Write-CCMLog -Path $LogFile -Message "Uninstall attempted and returned: $Installed." -Component $MyInvocation.MyCommand.Name -Type Info


                if ($Installed -eq "Error") {
                    Write-CCMLog -Path $LogFile -Message "Exiting due to error." -Component $MyInvocation.MyCommand.Name -Type Info
                    throw "Error encountered in installation, please check $LogFile for more details."
                }

                Write-CCMLog -Path $LogFile -Message "Script exiting early per Intune logic." -Component $MyInvocation.MyCommand.Name -Type Info
                # For Intune we want to validate uninstall success by reusing the detection script, then exit with either a retry or the exit code returned by Uninstall-Application.
                if ((Detect-Application) -eq $true) {exit 1618}
                else { exit $script:InstallerExitCode}
            }

            "CombinedInstallation" {
                # Stub, this method is not currently implemented for MECM.
                Write-CCMLog -Path $LogFile -Message "CombinedInstallation is not currently implemented for Intune. Exiting." -Component $MyInvocation.MyCommand.Name -Type Error
                exit -1
            }

            "CombinedUninstallation" {
                # Stub, this method is not currently implemented for Intune.
                Write-CCMLog -Path $LogFile -Message "CombinedUninstallation is not currently implemented for Intune. Exiting." -Component $MyInvocation.MyCommand.Name -Type Error
                exit -1
            }

        }
    }

    function Invoke-NoneLogic {
        Write-CCMLog -Path $LogFile -Message "Invoking logic for $ManagementSystem." -Component $MyInvocation.MyCommand.Name -Type Info

        # Move log file from temporary path to ManagementSystem-specific path.
        $NewLogFile = "$PSCommandPath.log"
        Move-CCMLog -Path $LogFile -Destination $NewLogFile
        $script:LogFile = $NewLogFile

        # Use switch based on $ScriptType to determine which logic to invoke
        Write-CCMLog -Path $LogFile -Message "Invoking logic for $ScriptType." -Component $MyInvocation.MyCommand.Name -Type Info
        switch ($ScriptType) {

            "Detection" {
                # Set $Detected once so we can reuse the output without calling the method multiple times.
                $Detected = Detect-Application

                # Log output.
                Write-CCMLog -Path $LogFile -Message "Detection succeeded: $Detected." -Component $MyInvocation.MyCommand.Name -Type Info
            }

            "Installation" {
                # Set $Installed once so we can reuse the output without calling the method multiple times.
                $Installed = Install-Application

                # Log output.
                Write-CCMLog -Path $LogFile -Message "Install attempted and returned: $Installed with exit code $script:InstallerExitCode." -Component $MyInvocation.MyCommand.Name -Type Info

                # For this logic (running script to remediate locally, testing) we want to rerun the detection script after attempting remediation
                # Set $Detected once so we can reuse the output without calling the method multiple times.
                $Detected = Detect-Application

                # Log output.
                Write-CCMLog -Path $LogFile -Message "Post-Install detection: $Detected." -Component $MyInvocation.MyCommand.Name -Type Info
            }

            "Uninstallation" {
                # Set $Installed once so we can reuse the output without calling the method multiple times.
                $Installed = Uninstall-Application

                # Log output.
                Write-CCMLog -Path $LogFile -Message "Uninstall attempted and returned: $Installed." -Component $MyInvocation.MyCommand.Name -Type Info

                # For this logic (running script to remediate locally, testing) we want to rerun the detection script after attempting remediation
                # Set $Detected once so we can reuse the output without calling the method multiple times.
                $Detected = Detect-Application

                # Log output.
                Write-CCMLog -Path $LogFile -Message "Post-Uninstall detection: $Detected." -Component $MyInvocation.MyCommand.Name -Type Info
            }

            "CombinedInstallation" {
                # For this logic we want to run the detection script, attempt installation if necessary, and then rerun the detection script.
                # Set $Detected once so we can reuse the output without calling the method multiple times.
                $Detected = Detect-Application

                # Log output.
                Write-CCMLog -Path $LogFile -Message "Detection succeeded: $Detected." -Component $MyInvocation.MyCommand.Name -Type Info

                # Test whether the application was detected.
                if ($Detected -ne $true) {
                    # Set $Installed once so we can reuse the output without calling the method multiple times.
                    $Installed = Install-Application

                    # Log output.
                    Write-CCMLog -Path $LogFile -Message "Install attempted and returned: $Installed with exit code $script:InstallerExitCode." -Component $MyInvocation.MyCommand.Name -Type Info

                    # For this logic (running script to remediate locally, testing) we want to rerun the detection script after attempting remediation
                    # Set $Detected once so we can reuse the output without calling the method multiple times.
                    $Detected = Detect-Application

                    # Log output.
                    Write-CCMLog -Path $LogFile -Message "Post-Install detection: $Detected." -Component $MyInvocation.MyCommand.Name -Type Info
                }
            }

            "CombinedUninstallation" {
                # For this logic we want to run the detection script, attempt installation if necessary, and then rerun the detection script.
                # Set $Detected once so we can reuse the output without calling the method multiple times.
                $Detected = Detect-Application

                # Log output.
                Write-CCMLog -Path $LogFile -Message "Detection succeeded: $Detected." -Component $MyInvocation.MyCommand.Name -Type Info

                # Test whether the application was detected.
                if ($Detected -ne $false) {
                    # Set $Installed once so we can reuse the output without calling the method multiple times.
                    $Installed = Uninstall-Application

                    # Log output.
                    Write-CCMLog -Path $LogFile -Message "Uninstall attempted and returned: $Installed." -Component $MyInvocation.MyCommand.Name -Type Info

                    # For this logic (running script to remediate locally, testing) we want to rerun the detection script after attempting remediation
                    # Set $Detected once so we can reuse the output without calling the method multiple times.
                    $Detected = Detect-Application

                    # Log output.
                    Write-CCMLog -Path $LogFile -Message "Post-Uninstall detection: $Detected." -Component $MyInvocation.MyCommand.Name -Type Info
                }
            }
        }
    }

    #endregion System-specific function definitions

    #region Script Logic

    # Write log stating the script is starting to C:\Temp\
    Write-CCMLog -Path $LogFile -Message "Starting script at $PSCommandPath" -Component $MyInvocation.MyCommand.Name -Type Info

    # Write log stating the script version information.
    Write-CCMLog -Path $LogFile -Message "$(Determine-ScriptVersion)" -Component $MyInvocation.MyCommand.Name -Type Info

    # Determine what architecture device is calling the script.
    Write-CCMLog -Path $LogFile -Message "Determining Architecture." -Component $MyInvocation.MyCommand.Name -Type Info
    $Architecture = (Determine-Architecture)

    # Determine what management system is calling the script.
    Write-CCMLog -Path $LogFile -Message "Determining ManagementSystem." -Component $MyInvocation.MyCommand.Name -Type Info
    $ManagementSystem = (Determine-ManagementSystem)

    # Determine what script type the script is being called as.
    Write-CCMLog -Path $LogFile -Message "Determining ScriptType." -Component $MyInvocation.MyCommand.Name -Type Info
    $ScriptType = (Determine-ScriptType)

    # Use switch to determine how to call script based on above values.
    Write-CCMLog -Path $LogFile -Message "Evaluating ManagementSystem to invoke system-specific logic." -Component $MyInvocation.MyCommand.Name -Type Info
    switch ($ManagementSystem) {
        "Intune" {Invoke-IntuneLogic}
        "MECM" {Invoke-MECMLogic}
        "ManageEngine" {Invoke-ManageEngineLogic}
        "None" {Invoke-NoneLogic}
    }

    # Log script completion
    Write-CCMLog -Path $LogFile -Message "Script run has completed." -Component $MyInvocation.MyCommand.Name -Type Info

    #endregion Script Logic
}