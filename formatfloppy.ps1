param(
    [Parameter(Mandatory=$true)]
    [string]$Drive
)

#region PROTECTIONS
# ----------------------------
$BlockedDrives = @("C","S","T","Z")

# protect by drive letter
if ($BlockedDrives -contains $DriveLetter.ToUpper()) {
    Write-Host ""
    Write-Host " PROTECTED DRIVE — $DriveLetter cannot be formatted."
    Write-Host ""
    exit
}

# protect anything not removable
try {
    $vol = Get-Volume -DriveLetter $DriveLetter -ErrorAction Stop
    if ($vol.DriveType -ne 'Removable') {
        Write-Host ""
        Write-Host " NOT REMOVABLE — Formatting blocked."
        Write-Host ""
        exit
    }
}
catch {
    Write-Host ""
    Write-Host " DRIVE UNKNOWN — Aborting."
    Write-Host ""
    exit
}

# protect all non-floppy sizes
try {
    $disk = Get-Partition -DriveLetter $DriveLetter | Get-Disk
    if ($disk.Size -gt 2MB) {
        Write-Host ""
        Write-Host " TOO LARGE — Not a floppy."
        Write-Host ""
        exit
    }
}
catch {
    Write-Host ""
    Write-Host " SIZE UNKNOWN — Aborting."
    Write-Host ""
    exit
}
#endregion

# ----------------------------
# SETTINGS
# ----------------------------
$BaseLabel   = "FLOPPY"
$DriveLetter = $Drive.TrimEnd(':')
$DiskCount   = 1

function Wait-ForDisk {
    while ($true) {
        try {
            Get-Volume -ErrorAction Stop | Out-Null
            return
        } catch {
            Write-Host "Waiting for disk..."
            Start-Sleep -Seconds 1
        }
    }
}

function Disk-Readable {
    try {
        Get-Volume -DriveLetter $DriveLetter -ErrorAction Stop | Out-Null
        return $true
    } catch {
        return $false
    }
}

function Disk-IsFormatted {
    param($LabelToMatch)

    try {
        $vol = Get-Volume -DriveLetter $DriveLetter -ErrorAction Stop
        if ($vol.FileSystem -match "FAT" -and $vol.FileSystemLabel -eq $LabelToMatch) {
            return $true
        }
        return $false
    } catch { return $false }
}

function Disk-IsWriteProtected {
    try {
        $testFile = Join-Path "$DriveLetter`:\" "write.test"
        Set-Content -Path $testFile -Value "test" -ErrorAction Stop
        Remove-Item $testFile -ErrorAction SilentlyContinue
        return $false
    } catch {
        return $true
    }
}

function Disk-HasBadSectors {
    try {
        $output = chkdsk $DriveLetter`: /F /R /X
        if ($output -match "bad sector" -or $output -match "unreadable") {
            return $true
        }
        return $false
    } catch {
        return $true
    }
}

function Disk-Eject {
    try {
        $vol = Get-Volume -DriveLetter $DriveLetter -ErrorAction Stop
        $vol | Set-Volume -DriveLetter $DriveLetter -NewDriveLetter $DriveLetter
    } catch {}
}

# ----------------------------
# MAIN LOOP
# ----------------------------

while ($true) {

    Clear-Host
    Write-Host "Drive selected: $Drive"
    Write-Host ""
    Write-Host "Insert disk and press ENTER"
    Write-Host "Type Q to quit"
    $input = Read-Host
    if ($input -match "^[Qq]") { break }

    Wait-ForDisk

    $LabelName = "$BaseLabel$DiskCount"

    # ========== SKIP IF ALREADY FORMATTED ==========
    if (Disk-IsFormatted $LabelName) {
        Write-Host ""
        Write-Host "Disk already formatted as $LabelName — skipping."
        Write-Host ""
        $DiskCount++
        continue
    }

    # ========== READ TEST ==========
    if (-not (Disk-Readable)) {
        Write-Host ""
        Write-Host "Disk unreadable — skipping."
        Write-Host ""
        continue
    }

    # ========== WRITE PROTECT TEST ==========
    if (Disk-IsWriteProtected) {
        Write-Host ""
        Write-Host "Write-protected media detected — cannot format."
        Write-Host ""
        continue
    }

    # ========== BAD SECTOR TEST ==========
    if (Disk-HasBadSectors) {
        Write-Host ""
        Write-Host "Disk contains bad sectors — unsafe to format."
        Write-Host ""
        continue
    }

    Write-Host ""
    Write-Host "Formatting $Drive as $LabelName..."
    Write-Host ""

    $errorBuffer = New-Object System.Collections.ArrayList
    $success = $false

    # ======================
    # RUN format.com
    # ======================

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "cmd.exe"
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardInput = $true
    $psi.CreateNoWindow = $true
    $psi.Arguments = "/c format $Drive /v:$LabelName /f:1440"

    $proc = [System.Diagnostics.Process]::Start($psi)

    while (-not $proc.HasExited) {

        $line = $proc.StandardOutput.ReadLine()

        if ($line -eq $null) { continue }

        # store raw output
        $null = $errorBuffer.Add($line)

        # detect progress
        if ($line -match "([0-9]+)\spercent\scompleted") {
            $pct = [int]$matches[1]
            Write-Progress -Activity "Formatting..." -PercentComplete $pct -Status "$pct% complete"
        }

        # detect yes/no prompt
        if ($line -match "Proceed with Format") {
            $proc.StandardInput.WriteLine("Y")
        }
    }

    Write-Progress -Activity "Formatting..." -Completed

    if ($proc.ExitCode -eq 0) {
        Write-Host ""
        Write-Host "Format successful."
        Write-Host ""
        $success = $true
    } else {
        Write-Host ""
        Write-Host "Format failed."
        Write-Host ""
    }

    # ======================
    # RESULT OUTPUT
    # ======================

    if (-not $success) {
        Write-Host "Error details:"
        Write-Host "----------------------"
        $errorBuffer | ForEach-Object { Write-Host $_ }
        Write-Host "----------------------"
    }

    # ======================
    # EJECT MEDIA
    # ======================
    Write-Host ""
    Write-Host "Ejecting media..."
    Disk-Eject

    Write-Host ""
    Write-Host "Insert next disk? Y/N"
    $again = Read-Host
    if ($again -notmatch "^[Yy]") { break }

    $DiskCount++
}

Write-Host ""
Write-Host "Done."
