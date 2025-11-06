# MonoRemediation ReadMe
In addition to being written for use by multiple management systems, this script also provides a monolithic Detection and Remediation script that can be forced to run as detection, remediation, or a combination by use of script name, command line arguments, or an internal $ScriptName variable. This allows reuse for multiple purposes without editing more than the detection logic, remediation logic, and initial variables, depending on the specifics of the management system specified.

# Usage Notes
These usage notes serve to capture specific details about how to implement and utilize the script across different management systems.

## No Management System
* $ScriptType and $ScriptName should not be specified.
#### Script Function 
* If detection only is desired, call with `-ScriptType Detection`.
* If remediation is desired for devices failing detection, call with `-ScriptType Combined`.
* If remediation is desired for all devices regardless of detection status, call with `-ScriptType Remediation`.

## MECM
For all MECM uses, $ScriptType and $ScriptName need to be specified in internal logic.

### Use as Run Script script
Runs one time on online devices within target.

#### Script Function
* If detection only is desired, $ScriptType should be set as `Detection`.
* If remediation is desired for devices failing detection, $ScriptType should be set as `Combined`.
* If remediation is desired for all devices regardless of detection status, $ScriptType should be set as `Remediation`.

### Use as Configuration Item Discovery/Remediation scripts
* Discovery runs based on baseline schedule, Remediation runs on failed detection.
#### Script Function
* $ScriptType on discovery script should be set to `Detection`.
* $ScriptType on remediation script should be set to `Remediation`.

* If detection only is desired, configure baseline action to Monitor.
* If remediation is desired, configure baseline action to Remediate, and select whether remediation should happen during Maintenance Window or any time.

## Intune

### Use as Platform Script script
Runs one time on devices within target.

$ScriptType and $ScriptName need to be specified in internal logic.
* While the portal appears to preserve name, downloaded script on clients is saved as [GUID].ps1, breaking logic to determine $ScriptType programatically.
#### Script Function
* If detection only is desired, $ScriptType should be set as `Detection` (known broken, even failed detections return success).
* If remediation is desired for devices failing detection, $ScriptType should be set as `Combined` (possibly broken, expected even failed detections return success).
* If remediation is desired for all devices regardless of detection status, $ScriptType should be set as `Remediation` (unknown state).

### Use as Proactive Remediation Detection/Remediation scripts