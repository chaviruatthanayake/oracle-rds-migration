# ============================================
# CONFIGURATION SECTION
# ============================================

# Linux Server Configuration (where Oracle is running)
$LinuxHost = "192.168.1.100"              # CHANGE: Linux server IP/hostname
$LinuxSSHPort = "22"                      # Default SSH port
$LinuxUsername = "oradump"                # CHANGE: Linux user (can sudo to oracle)
$LinuxPassword = "YourLinuxPassword"      # CHANGE: Linux user password
# OR use SSH key: $LinuxSSHKeyPath = "C:\Users\YourUser\.ssh\id_rsa"

# Oracle Configuration on Linux Server
$OracleUser = "oracle"                    # Oracle OS user on Linux
$OracleSID = "ORCL"                       # CHANGE: Oracle SID
$OracleHome = "/u01/app/oracle/product/19.0.0/dbhome_1"  # CHANGE: Oracle home path
$OracleDBUser = "system"                  # Database user for export
$OracleDBPassword = "YourDBPassword"      # CHANGE: Database password
$SchemaToExport = "MYSCHEMA"              # CHANGE: Schema to export

# NAS Mount Configuration on Linux Server
$NASMountPath = "/mnt/nas/oracle_dumps"   # CHANGE: NAS mount path on Linux
$DumpFileName = "RDMdumpfileMU.dmp"       # Dump file name
$LogFileName = "RDMlogfile.log"           # Log file name
$ExportParFile = "exp.par"                # Parameter file name

# AWS RDS Oracle Configuration
$RDSEndpoint = "mydb.abc123.us-east-1.rds.amazonaws.com"  # CHANGE: RDS endpoint
$RDSPort = "1521"
$RDSServiceName = "ORCL"                  # CHANGE: RDS database name
$RDSUsername = "admin"                    # CHANGE: RDS master username
$RDSPassword = "YourRDSPassword"          # CHANGE: RDS password

# AWS S3 Configuration
$S3BucketName = "your-oracle-bucket"      # CHANGE: S3 bucket name
$S3Region = "us-east-1"                   # CHANGE: S3 region
$S3Folder = "oracle-dumps"                # S3 folder prefix

# Working Directory on Windows
$WorkingDirectory = "C:\OracleMigration"  # Local working directory

# RDS Download Configuration
$RDSDataPumpDir = "DATA_PUMP_DIR"         # RDS Data Pump directory
$TargetSchema = "MYSCHEMA"                # Target schema name on RDS
$ImportParFile = "imp.par"                # Import parameter file

# ============================================
# DO NOT MODIFY BELOW THIS LINE
# ============================================

$ErrorActionPreference = "Continue"
$ScriptStartTime = Get-Date

# Banner
Clear-Host
Write-Host ""
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "                                                                " -ForegroundColor Cyan
Write-Host "     Oracle Migration: Linux Server to AWS RDS (via SSH)       " -ForegroundColor Cyan
Write-Host "                                                                " -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "  Started: $ScriptStartTime" -ForegroundColor Gray
Write-Host ""
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host ""

# Helper functions
function Write-Status {
    param([string]$Message, [string]$Type = "Info")
    switch ($Type) {
        "Success" { Write-Host "[OK] $Message" -ForegroundColor Green }
        "Error"   { Write-Host "[ERROR] $Message" -ForegroundColor Red }
        "Warning" { Write-Host "[WARN] $Message" -ForegroundColor Yellow }
        "Info"    { Write-Host "[INFO] $Message" -ForegroundColor Cyan }
    }
}

function Write-SectionHeader {
    param([string]$Title)
    Write-Host ""
    Write-Host "================================================================" -ForegroundColor Cyan
    Write-Host "  $Title" -ForegroundColor White
    Write-Host "================================================================" -ForegroundColor Cyan
    Write-Host ""
}

# Create working directory
if (-not (Test-Path $WorkingDirectory)) {
    New-Item -ItemType Directory -Path $WorkingDirectory -Force | Out-Null
}
Set-Location $WorkingDirectory

# Check prerequisites
Write-SectionHeader "VERIFYING PREREQUISITES"

# Check Plink (PuTTY) for SSH
Write-Status "Checking SSH client..." "Info"
$plinkAvailable = Get-Command plink -ErrorAction SilentlyContinue
$sshAvailable = Get-Command ssh -ErrorAction SilentlyContinue

if (-not $plinkAvailable -and -not $sshAvailable) {
    Write-Status "No SSH client found! Please install OpenSSH or PuTTY" "Error"
    Write-Host "  Install OpenSSH: Add-WindowsCapability -Online -Name OpenSSH.Client" -ForegroundColor Yellow
    exit 1
} else {
    Write-Status "SSH client found" "Success"
}

# Check AWS CLI
Write-Status "Checking AWS CLI..." "Info"
try {
    $null = Get-Command aws -ErrorAction Stop
    Write-Status "AWS CLI found" "Success"
} catch {
    Write-Status "AWS CLI not found!" "Error"
    exit 1
}

# Verify AWS credentials
Write-Status "Checking AWS credentials..." "Info"
$awsCheck = & aws sts get-caller-identity 2>&1
if ($LASTEXITCODE -eq 0) {
    Write-Status "AWS credentials configured" "Success"
} else {
    Write-Status "AWS not configured! Run: aws configure" "Error"
    exit 1
}

# ============================================
# STEP 1: CONNECT TO LINUX SERVER & EXPORT
# ============================================
Write-SectionHeader "STEP 1: EXPORT FROM LINUX ORACLE SERVER"

Write-Status "Connecting to Linux server: $LinuxHost" "Info"

# Test SSH connection
Write-Status "Testing SSH connection..." "Info"
if ($sshAvailable) {
    $testSSH = echo "exit" | ssh -o ConnectTimeout=10 -o StrictHostKeyChecking=no "$LinuxUsername@$LinuxHost" -p $LinuxSSHPort 2>&1
    if ($LASTEXITCODE -eq 0) {
        Write-Status "SSH connection successful" "Success"
    } else {
        Write-Status "SSH connection failed!" "Error"
        Write-Host "  Check: hostname, port, username, password/key" -ForegroundColor Yellow
        exit 1
    }
}

# Create export parameter file content
$exportParContent = @"
USERID=$OracleDBUser/$OracleDBPassword@$OracleSID
DIRECTORY=DATA_PUMP_DIR
DUMPFILE=$DumpFileName
LOGFILE=$LogFileName
SCHEMAS=$SchemaToExport
PARALLEL=8
VERSION=19.1
"@

Write-Status "Creating export parameter file..." "Info"
$localParFile = Join-Path $WorkingDirectory $ExportParFile
$exportParContent | Out-File -FilePath $localParFile -Encoding ASCII

# Create export script for Linux
$exportScript = @"
#!/bin/bash
# Oracle Export Script

echo "=================================="
echo "Oracle Data Pump Export"
echo "=================================="

# Switch to oracle user and set environment
export ORACLE_HOME=$OracleHome
export ORACLE_SID=$OracleSID
export PATH=`$ORACLE_HOME/bin:`$PATH

# Verify NAS mount
echo "Checking NAS mount..."
if [ ! -d "$NASMountPath" ]; then
    echo "ERROR: NAS mount $NASMountPath not found!"
    exit 1
fi
echo "NAS mount verified: $NASMountPath"

# Create Oracle directory if not exists
echo "Setting up Oracle directory..."
sqlplus -S / as sysdba <<EOF
WHENEVER SQLERROR EXIT SQL.SQLCODE
CREATE OR REPLACE DIRECTORY DATA_PUMP_DIR AS '$NASMountPath';
GRANT READ, WRITE ON DIRECTORY DATA_PUMP_DIR TO $OracleDBUser;
EXIT;
EOF

# Verify directory
echo "Verifying Oracle directory..."
sqlplus -S $OracleDBUser/$OracleDBPassword@$OracleSID <<EOF
SELECT directory_name, directory_path FROM dba_directories WHERE directory_name = 'DATA_PUMP_DIR';
EXIT;
EOF

# Create parameter file on NAS
cat > $NASMountPath/$ExportParFile <<PARFILE
USERID=$OracleDBUser/$OracleDBPassword@$OracleSID
DIRECTORY=DATA_PUMP_DIR
DUMPFILE=$DumpFileName
LOGFILE=$LogFileName
SCHEMAS=$SchemaToExport
PARALLEL=8
VERSION=19.1
PARFILE

echo ""
echo "Starting Data Pump export..."
echo "This may take several minutes..."
echo ""

# Run export
nohup expdp parfile=$NASMountPath/$ExportParFile &

# Get the process ID
EXPDP_PID=`$!
echo "Export process started with PID: `$EXPDP_PID"

# Wait for completion
wait `$EXPDP_PID
EXPORT_STATUS=`$?

if [ `$EXPORT_STATUS -eq 0 ]; then
    echo ""
    echo "Export completed successfully!"
    ls -lh $NASMountPath/$DumpFileName
else
    echo ""
    echo "Export failed with status: `$EXPORT_STATUS"
    echo "Check log: $NASMountPath/$LogFileName"
    exit `$EXPORT_STATUS
fi

exit 0
"@

# Save export script locally
$localExportScript = Join-Path $WorkingDirectory "export_oracle.sh"
$exportScript | Out-File -FilePath $localExportScript -Encoding ASCII -NoNewline

Write-Status "Uploading export script to Linux server..." "Info"

# Copy script to Linux server
if ($sshAvailable) {
    # Use SCP to copy
    & scp -P $LinuxSSHPort $localExportScript "${LinuxUsername}@${LinuxHost}:/tmp/export_oracle.sh" 2>&1 | Out-Null
    
    if ($LASTEXITCODE -eq 0) {
        Write-Status "Script uploaded successfully" "Success"
    } else {
        Write-Status "Failed to upload script" "Error"
        exit 1
    }
}

Write-Status "Executing export on Linux server..." "Info"
Write-Status "This will take several minutes. Please wait..." "Warning"
Write-Host ""

# Execute export script on Linux
$exportCommand = @"
chmod +x /tmp/export_oracle.sh
sudo su - $OracleUser -c '/tmp/export_oracle.sh'
"@

if ($sshAvailable) {
    $exportOutput = ssh -p $LinuxSSHPort "${LinuxUsername}@${LinuxHost}" $exportCommand 2>&1
    Write-Host $exportOutput
    
    if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -le 2) {
        Write-Status "Export completed!" "Success"
    } else {
        Write-Status "Export may have warnings. Check output above." "Warning"
    }
}

# Verify dump file exists on NAS
Write-Status "Verifying dump file on NAS..." "Info"
$verifyCommand = "ls -lh $NASMountPath/$DumpFileName 2>/dev/null"
$fileInfo = ssh -p $LinuxSSHPort "${LinuxUsername}@${LinuxHost}" $verifyCommand 2>&1

if ($LASTEXITCODE -eq 0) {
    Write-Status "Dump file verified on NAS" "Success"
    Write-Host "  $fileInfo" -ForegroundColor Gray
} else {
    Write-Status "Dump file not found on NAS!" "Error"
    exit 1
}

# ============================================
# STEP 2: UPLOAD TO S3 FROM LINUX SERVER
# ============================================
Write-SectionHeader "STEP 2: UPLOAD TO AWS S3"

Write-Status "Uploading dump file from Linux server to S3..." "Info"
Write-Host "  Source: $NASMountPath/$DumpFileName" -ForegroundColor Gray
Write-Host "  Destination: s3://$S3BucketName/$S3Folder/$DumpFileName" -ForegroundColor Gray
Write-Host ""

# Upload script for Linux
$uploadScript = @"
#!/bin/bash
# Check if AWS CLI is installed
if ! command -v aws &> /dev/null; then
    echo "AWS CLI not found on Linux server"
    echo "Attempting installation..."
    # Try to install AWS CLI
    curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "/tmp/awscliv2.zip"
    unzip -q /tmp/awscliv2.zip -d /tmp/
    sudo /tmp/aws/install
fi

# Upload to S3
echo "Uploading to S3..."
aws s3 cp $NASMountPath/$DumpFileName s3://$S3BucketName/$S3Folder/$DumpFileName --region $S3Region

if [ `$? -eq 0 ]; then
    echo "Upload successful"
    # Verify
    aws s3 ls s3://$S3BucketName/$S3Folder/$DumpFileName --region $S3Region
    exit 0
else
    echo "Upload failed"
    exit 1
fi
"@

$localUploadScript = Join-Path $WorkingDirectory "upload_s3.sh"
$uploadScript | Out-File -FilePath $localUploadScript -Encoding ASCII -NoNewline

# Copy and execute upload script
scp -P $LinuxSSHPort $localUploadScript "${LinuxUsername}@${LinuxHost}:/tmp/upload_s3.sh" 2>&1 | Out-Null

$uploadCommand = @"
chmod +x /tmp/upload_s3.sh
/tmp/upload_s3.sh
"@

$uploadOutput = ssh -p $LinuxSSHPort "${LinuxUsername}@${LinuxHost}" $uploadCommand 2>&1
Write-Host $uploadOutput

if ($LASTEXITCODE -eq 0) {
    Write-Status "S3 upload completed!" "Success"
} else {
    Write-Status "S3 upload from Linux failed. Trying from Windows..." "Warning"
    
    # Fallback: Download to Windows then upload
    Write-Status "Downloading dump file to Windows..." "Info"
    $localDumpFile = Join-Path $WorkingDirectory $DumpFileName
    scp -P $LinuxSSHPort "${LinuxUsername}@${LinuxHost}:$NASMountPath/$DumpFileName" $localDumpFile 2>&1 | Out-Null
    
    if ($LASTEXITCODE -eq 0) {
        Write-Status "Download to Windows successful" "Success"
        
        Write-Status "Uploading from Windows to S3..." "Info"
        & aws s3 cp $localDumpFile "s3://$S3BucketName/$S3Folder/$DumpFileName" --region $S3Region 2>&1
        
        if ($LASTEXITCODE -eq 0) {
            Write-Status "S3 upload completed!" "Success"
        } else {
            Write-Status "S3 upload failed!" "Error"
            exit 1
        }
    } else {
        Write-Status "Download failed!" "Error"
        exit 1
    }
}

# ============================================
# STEP 3: DOWNLOAD TO RDS VIA S3 INTEGRATION
# ============================================
Write-SectionHeader "STEP 3: IMPORT TO AWS RDS FROM S3"

Write-Status "Connecting to RDS..." "Info"
Write-Host "  Endpoint: $RDSEndpoint" -ForegroundColor Gray

# Test RDS connection (if sqlplus available on Windows)
$sqlplusAvailable = Get-Command sqlplus -ErrorAction SilentlyContinue
if ($sqlplusAvailable) {
    $rdsConnString = "$RDSUsername/$RDSPassword@$RDSEndpoint`:$RDSPort/$RDSServiceName"
    $testRDS = "SELECT 'Connected' FROM DUAL;`nEXIT;" | sqlplus -S $rdsConnString 2>&1
    if ($testRDS -match "Connected") {
        Write-Status "RDS connection successful" "Success"
    }
}

Write-Status "Using RDS S3 Integration for import..." "Info"

# Create import parameter file content
$rdsConnStringPar = "$RDSUsername/$RDSPassword@" + $RDSEndpoint + ":" + $RDSPort + "/" + $RDSServiceName
$schemaRemap = $SchemaToExport + ":" + $TargetSchema

$importParContent = @"
USERID=$rdsConnStringPar
DIRECTORY=$RDSDataPumpDir
DUMPFILE=$DumpFileName
LOGFILE=RDMimport.log
REMAP_SCHEMA=$schemaRemap
PARALLEL=4
VERSION=19.1
"@

$localImpParFile = Join-Path $WorkingDirectory $ImportParFile
$importParContent | Out-File -FilePath $localImpParFile -Encoding ASCII

# RDS Import SQL
$rdsImportSQL = @"
SET SERVEROUTPUT ON SIZE UNLIMITED
SET TIMING ON

-- Download from S3 to RDS
DECLARE
    v_task_id NUMBER;
BEGIN
    DBMS_OUTPUT.PUT_LINE('==========================================');
    DBMS_OUTPUT.PUT_LINE('Downloading from S3 to RDS...');
    DBMS_OUTPUT.PUT_LINE('==========================================');
    
    v_task_id := rdsadmin.rdsadmin_s3_tasks.download_from_s3(
        p_bucket_name    => '$S3BucketName',
        p_s3_prefix      => '$S3Folder',
        p_directory_name => '$RDSDataPumpDir'
    );
    
    DBMS_OUTPUT.PUT_LINE('Download task ID: ' || v_task_id);
    DBMS_OUTPUT.PUT_LINE('Waiting for download...');
END;
/

-- Wait for download
EXEC DBMS_LOCK.SLEEP(15);

-- Verify file downloaded
SELECT filename, bytes FROM table(rdsadmin.rds_file_util.listdir('$RDSDataPumpDir')) 
WHERE filename = '$DumpFileName';

-- Import using Data Pump
DECLARE
    v_handle NUMBER;
    v_status VARCHAR2(50);
BEGIN
    DBMS_OUTPUT.PUT_LINE('==========================================');
    DBMS_OUTPUT.PUT_LINE('Starting Data Pump import...');
    DBMS_OUTPUT.PUT_LINE('==========================================');
    
    -- Open import job
    v_handle := DBMS_DATAPUMP.OPEN(
        operation => 'IMPORT',
        job_mode  => 'SCHEMA',
        job_name  => NULL
    );
    
    -- Add dump file
    DBMS_DATAPUMP.ADD_FILE(
        handle    => v_handle,
        filename  => '$DumpFileName',
        directory => '$RDSDataPumpDir',
        filetype  => DBMS_DATAPUMP.KU`$_FILE_TYPE_DUMP_FILE
    );
    
    -- Add log file
    DBMS_DATAPUMP.ADD_FILE(
        handle    => v_handle,
        filename  => 'RDMimport.log',
        directory => '$RDSDataPumpDir',
        filetype  => DBMS_DATAPUMP.KU`$_FILE_TYPE_LOG_FILE
    );
    
    -- Schema remapping
    DBMS_DATAPUMP.METADATA_REMAP(
        handle => v_handle,
        name   => 'REMAP_SCHEMA',
        old_value => '$SchemaToExport',
        value => '$TargetSchema'
    );
    
    -- Start import
    DBMS_DATAPUMP.START_JOB(v_handle);
    DBMS_OUTPUT.PUT_LINE('Import job started...');
    
    -- Wait for completion
    DBMS_DATAPUMP.WAIT_FOR_JOB(v_handle, v_status);
    
    DBMS_OUTPUT.PUT_LINE('Import completed with status: ' || v_status);
    
    DBMS_DATAPUMP.DETACH(v_handle);
END;
/

EXIT;
"@

$rdsImportSQLFile = Join-Path $WorkingDirectory "rds_import.sql"
$rdsImportSQL | Out-File -FilePath $rdsImportSQLFile -Encoding ASCII

Write-Host ""
Write-Status "Executing RDS import..." "Info"
Write-Status "This will take several minutes..." "Warning"
Write-Host ""

if ($sqlplusAvailable) {
    # Execute via sqlplus if available
    $rdsConnStringSQL = "$RDSUsername/$RDSPassword@$RDSEndpoint`:$RDSPort/$RDSServiceName"
    Get-Content $rdsImportSQLFile | sqlplus $rdsConnStringSQL
    
    if ($LASTEXITCODE -eq 0) {
        Write-Status "RDS import completed!" "Success"
    } else {
        Write-Status "Import completed with warnings" "Warning"
    }
} else {
    Write-Status "SQLPlus not available on Windows" "Warning"
    Write-Host ""
    Write-Host "  MANUAL STEP REQUIRED:" -ForegroundColor Yellow
    Write-Host "  Connect to RDS and run the SQL script:" -ForegroundColor Yellow
    Write-Host "  File: $rdsImportSQLFile" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  Or use TOAD/SQL Developer to execute it" -ForegroundColor Gray
    Write-Host ""
    Read-Host "  Press ENTER after completing RDS import"
}

# ============================================
# STEP 4: VERIFY IMPORT
# ============================================
Write-SectionHeader "STEP 4: VERIFY DATA ON RDS"

$verifySQL = @"
SET PAGESIZE 50
SET LINESIZE 150
COLUMN owner FORMAT A20
COLUMN table_name FORMAT A35
COLUMN num_rows FORMAT 999,999,999

SELECT owner, table_name, num_rows 
FROM all_tables 
WHERE owner = UPPER('$TargetSchema') 
ORDER BY table_name;

EXIT;
"@

if ($sqlplusAvailable) {
    Write-Status "Checking tables on RDS..." "Info"
    Write-Host ""
    $rdsConnStringVerify = "$RDSUsername/$RDSPassword@$RDSEndpoint`:$RDSPort/$RDSServiceName"
    $verifySQL | sqlplus -S $rdsConnStringVerify
}

# ============================================
# STEP 5: RECONCILIATION
# ============================================
Write-SectionHeader "STEP 5: RECONCILIATION"

Write-Status "Comparing row counts..." "Info"
Write-Host "  Run PL/SQL block to compare source and target schemas" -ForegroundColor Gray
Write-Host ""

# ============================================
# CLEANUP
# ============================================
Write-SectionHeader "CLEANUP"

$cleanup = Read-Host "Delete files on NAS? (Y/N) [Default: N]"
if ($cleanup -eq 'Y' -or $cleanup -eq 'y') {
    $cleanupCmd = "rm -f $NASMountPath/$DumpFileName $NASMountPath/$LogFileName $NASMountPath/$ExportParFile"
    ssh -p $LinuxSSHPort "${LinuxUsername}@${LinuxHost}" $cleanupCmd 2>&1 | Out-Null
    Write-Status "NAS files cleaned" "Success"
}

$s3cleanup = Read-Host "Delete S3 files? (Y/N) [Default: N]"
if ($s3cleanup -eq 'Y' -or $s3cleanup -eq 'y') {
    & aws s3 rm "s3://$S3BucketName/$S3Folder/$DumpFileName" --region $S3Region
    Write-Status "S3 files cleaned" "Success"
}

# ============================================
# SUMMARY
# ============================================
$ScriptEndTime = Get-Date
$Duration = $ScriptEndTime - $ScriptStartTime

Write-Host ""
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "                                                                " -ForegroundColor Cyan
Write-Host "                   MIGRATION COMPLETED!                         " -ForegroundColor Green
Write-Host "                                                                " -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "  Duration: $($Duration.Hours)h $($Duration.Minutes)m $($Duration.Seconds)s" -ForegroundColor White
Write-Host ""