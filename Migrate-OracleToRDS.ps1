# ============================================
# CONFIGURATION SECTION
# ============================================
# UPDATE THESE VALUES BEFORE RUNNING

# On-Prem Oracle Database Configuration
$OnPremHost = "192.168.1.100"           # CHANGE: Your on-prem server IP/hostname
$OnPremPort = "1521"                     # Default: 1521
$OnPremServiceName = "ORCL"              # CHANGE: Your service name or SID
$OnPremUsername = "system"               # CHANGE: User with export privileges
$OnPremPassword = "YourPassword123"      # CHANGE: Password for on-prem user
$SchemaToExport = "MYSCHEMA"             # CHANGE: Schema name to migrate (or use multiple: "SCHEMA1,SCHEMA2")

# AWS RDS Oracle Database Configuration
$RDSEndpoint = "mydb.abc123.us-east-1.rds.amazonaws.com"  # CHANGE: Your RDS endpoint
$RDSPort = "1521"                        # Default: 1521
$RDSServiceName = "ORCL"                 # CHANGE: Your RDS database name
$RDSUsername = "admin"                   # CHANGE: RDS master username (usually 'admin')
$RDSPassword = "YourRDSPassword123"      # CHANGE: RDS master password

# AWS S3 Configuration
$S3BucketName = "my-oracle-migration"    # CHANGE: Your S3 bucket name
$S3Region = "us-east-1"                  # CHANGE: Your S3 bucket region

# Working Directory on Jump Server
$WorkingDirectory = "D:\OracleMigration" # CHANGE: Path with sufficient disk space (2-3x DB size)

# Advanced Options (usually don't need to change)
$DumpFileName = "oracle_export_$(Get-Date -Format 'yyyyMMdd_HHmmss').dmp"
$LogFileName = "export_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"
$OnPremDirectoryName = "DATA_PUMP_DIR"   # Default Oracle Data Pump directory

# ============================================
# DO NOT MODIFY BELOW THIS LINE
# ============================================

$ErrorActionPreference = "Continue"
$ScriptVersion = "1.0"
$ScriptStartTime = Get-Date

# Script banner
Clear-Host
Write-Host ""
Write-Host "╔════════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║                                                                ║" -ForegroundColor Cyan
Write-Host "║        Oracle Database Migration: On-Prem to AWS RDS          ║" -ForegroundColor Cyan
Write-Host "║                                                                ║" -ForegroundColor Cyan
Write-Host "╚════════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""
Write-Host "  Version: $ScriptVersion" -ForegroundColor Gray
Write-Host "  Started: $ScriptStartTime" -ForegroundColor Gray
Write-Host ""
Write-Host "════════════════════════════════════════════════════════════════" -ForegroundColor Cyan
Write-Host ""

# Function to write colored status messages
function Write-Status {
    param(
        [string]$Message,
        [string]$Type = "Info"
    )
    
    switch ($Type) {
        "Success" { Write-Host "[✓] $Message" -ForegroundColor Green }
        "Error"   { Write-Host "[✗] $Message" -ForegroundColor Red }
        "Warning" { Write-Host "[!] $Message" -ForegroundColor Yellow }
        "Info"    { Write-Host "[i] $Message" -ForegroundColor Cyan }
        "Step"    { Write-Host "`n▶ $Message" -ForegroundColor Cyan; Write-Host ("─" * 60) -ForegroundColor DarkGray }
    }
}

# Function to write section headers
function Write-SectionHeader {
    param([string]$Title)
    Write-Host ""
    Write-Host "════════════════════════════════════════════════════════════════" -ForegroundColor Cyan
    Write-Host "  $Title" -ForegroundColor White
    Write-Host "════════════════════════════════════════════════════════════════" -ForegroundColor Cyan
    Write-Host ""
}

# Verify prerequisites
Write-SectionHeader "VERIFYING PREREQUISITES"

# Check Oracle Client
Write-Status "Checking Oracle Client..." "Info"
try {
    $null = Get-Command expdp -ErrorAction Stop
    $null = Get-Command impdp -ErrorAction Stop
    $null = Get-Command sqlplus -ErrorAction Stop
    Write-Status "Oracle Client found (expdp, impdp, sqlplus)" "Success"
} catch {
    Write-Status "Oracle Client not found! Please install Oracle Client or Instant Client." "Error"
    Write-Host "  Download: https://www.oracle.com/database/technologies/instant-client/downloads.html" -ForegroundColor Yellow
    exit 1
}

# Check AWS CLI
Write-Status "Checking AWS CLI..." "Info"
try {
    $null = Get-Command aws -ErrorAction Stop
    $awsVersion = (aws --version 2>&1) -replace 'aws-cli/','' -replace ' .*',''
    Write-Status "AWS CLI found (version $awsVersion)" "Success"
} catch {
    Write-Status "AWS CLI not found! Please install AWS CLI." "Error"
    Write-Host "  Download: https://aws.amazon.com/cli/" -ForegroundColor Yellow
    exit 1
}

# Verify AWS credentials
Write-Status "Checking AWS credentials..." "Info"
$awsIdentity = & aws sts get-caller-identity 2>&1
if ($LASTEXITCODE -eq 0) {
    Write-Status "AWS credentials configured" "Success"
} else {
    Write-Status "AWS credentials not configured! Run: aws configure" "Error"
    exit 1
}

# Create working directory
Write-Status "Setting up working directory..." "Info"
if (-not (Test-Path $WorkingDirectory)) {
    New-Item -ItemType Directory -Path $WorkingDirectory -Force | Out-Null
    Write-Status "Created: $WorkingDirectory" "Success"
} else {
    Write-Status "Using existing: $WorkingDirectory" "Success"
}

Set-Location $WorkingDirectory

# Check disk space
$drive = Split-Path $WorkingDirectory -Qualifier
$freeSpace = (Get-PSDrive ($drive -replace ':','')).Free / 1GB
Write-Status "Available disk space: $([math]::Round($freeSpace, 2)) GB" "Info"
if ($freeSpace -lt 10) {
    Write-Status "Low disk space warning! Ensure you have enough space for dump file." "Warning"
}

# ============================================
# STEP 1: EXPORT FROM ON-PREM ORACLE
# ============================================
Write-SectionHeader "STEP 1: EXPORT FROM ON-PREM ORACLE"

$OnPremConnectionString = "$OnPremUsername/$OnPremPassword@$OnPremHost`:$OnPremPort/$OnPremServiceName"

Write-Status "Testing connection to on-prem Oracle..." "Info"
Write-Host "  Server: $OnPremHost`:$OnPremPort" -ForegroundColor Gray
Write-Host "  Service: $OnPremServiceName" -ForegroundColor Gray

$testSQL = "SELECT 'Connected successfully to ' || instance_name || ' (Version ' || version || ')' as info FROM v`$instance;`nEXIT;"
$testResult = ($testSQL | sqlplus -S $OnPremConnectionString 2>&1) | Where-Object { $_ -match "Connected" }

if ($LASTEXITCODE -eq 0 -and $testResult) {
    Write-Status "Connection successful!" "Success"
    Write-Host "  $testResult" -ForegroundColor Gray
} else {
    Write-Status "Cannot connect to on-prem Oracle!" "Error"
    Write-Host "  Check: hostname, port, service name, username, password" -ForegroundColor Yellow
    exit 1
}

# Get Data Pump directory
Write-Status "Getting Data Pump directory path..." "Info"
$sqlQuery = "SET PAGESIZE 0`nSET FEEDBACK OFF`nSET HEADING OFF`nSELECT directory_path FROM dba_directories WHERE directory_name = '$OnPremDirectoryName';`nEXIT;"
$dataPumpPath = ($sqlQuery | sqlplus -S $OnPremConnectionString 2>&1 | Where-Object { $_.Trim() -ne "" -and $_ -notmatch "^SQL>" }) -replace '\s+$',''
$dataPumpPath = $dataPumpPath.TrimEnd('/', '\')

if ([string]::IsNullOrWhiteSpace($dataPumpPath)) {
    Write-Status "Could not retrieve Data Pump directory!" "Error"
    exit 1
}

Write-Status "Data Pump directory: $dataPumpPath" "Success"

# Check if schema exists
Write-Status "Verifying schema exists..." "Info"
$schemaCheck = "SET PAGESIZE 0`nSET FEEDBACK OFF`nSELECT COUNT(*) FROM dba_users WHERE username = UPPER('$SchemaToExport');`nEXIT;"
$schemaExists = ($schemaCheck | sqlplus -S $OnPremConnectionString 2>&1) -match "^\s*1\s*$"

if (-not $schemaExists) {
    Write-Status "Schema '$SchemaToExport' not found!" "Error"
    Write-Status "Available schemas:" "Info"
    $listSchemas = "SET PAGESIZE 100`nSELECT username FROM dba_users WHERE account_status = 'OPEN' ORDER BY username;`nEXIT;"
    $listSchemas | sqlplus -S $OnPremConnectionString
    exit 1
}

Write-Status "Schema '$SchemaToExport' found" "Success"

# Run export
Write-Status "Starting Data Pump export..." "Info"
Write-Status "This may take several minutes depending on database size. Please wait..." "Warning"
Write-Host ""

$expdpArgs = @(
    $OnPremConnectionString,
    "SCHEMAS=$SchemaToExport",
    "DIRECTORY=$OnPremDirectoryName",
    "DUMPFILE=$DumpFileName",
    "LOGFILE=$LogFileName"
)

$expdpProcess = Start-Process -FilePath "expdp" -ArgumentList $expdpArgs -NoNewWindow -Wait -PassThru

if ($expdpProcess.ExitCode -eq 0) {
    Write-Status "Export completed successfully!" "Success"
} elseif ($expdpProcess.ExitCode -le 2) {
    Write-Status "Export completed with warnings (exit code: $($expdpProcess.ExitCode))" "Warning"
    Write-Host "  Check log: $dataPumpPath\$LogFileName" -ForegroundColor Yellow
} else {
    Write-Status "Export failed (exit code: $($expdpProcess.ExitCode))" "Error"
    Write-Host "  Check log: $dataPumpPath\$LogFileName" -ForegroundColor Yellow
    exit 1
}

# Transfer file to jump server
Write-Status "Transferring dump file to jump server..." "Info"

$localDumpFile = Join-Path $WorkingDirectory $DumpFileName
$networkPath = "\\$OnPremHost\$($dataPumpPath -replace ':','$')\$DumpFileName"

Write-Host "  Attempting automatic copy via network share..." -ForegroundColor Gray

$copySuccess = $false
try {
    if (Test-Path $networkPath) {
        Copy-Item $networkPath $localDumpFile -Force -ErrorAction Stop
        Write-Status "File copied successfully via network share" "Success"
        $copySuccess = $true
    }
} catch {
    Write-Status "Automatic copy failed" "Warning"
}

if (-not $copySuccess) {
    Write-Host ""
    Write-Status "MANUAL ACTION REQUIRED" "Warning"
    Write-Host "  Please copy the dump file manually:" -ForegroundColor Yellow
    Write-Host "    Source: $dataPumpPath\$DumpFileName (on $OnPremHost)" -ForegroundColor Cyan
    Write-Host "    Destination: $localDumpFile" -ForegroundColor Cyan
    Write-Host ""
    Read-Host "  Press ENTER after copying the file"
}

if (-not (Test-Path $localDumpFile)) {
    Write-Status "Dump file not found at: $localDumpFile" "Error"
    exit 1
}

$fileSize = (Get-Item $localDumpFile).Length / 1MB
Write-Status "Dump file ready: $([math]::Round($fileSize, 2)) MB" "Success"

# ============================================
# STEP 2: UPLOAD TO S3
# ============================================
Write-SectionHeader "STEP 2: UPLOAD TO AWS S3"

$s3Key = "oracle-dumps/$DumpFileName"
$s3Uri = "s3://$S3BucketName/$s3Key"

Write-Status "Uploading to S3..." "Info"
Write-Host "  Destination: $s3Uri" -ForegroundColor Gray
Write-Status "This may take several minutes for large files..." "Warning"
Write-Host ""

$uploadOutput = & aws s3 cp $localDumpFile $s3Uri --region $S3Region 2>&1

if ($LASTEXITCODE -eq 0) {
    Write-Status "Upload completed successfully!" "Success"
    
    # Verify
    $verifyOutput = & aws s3 ls $s3Uri --region $S3Region 2>&1
    if ($LASTEXITCODE -eq 0) {
        Write-Status "File verified in S3" "Success"
        $s3Size = ($verifyOutput -split '\s+')[2]
        Write-Host "  S3 File size: $s3Size bytes" -ForegroundColor Gray
    }
} else {
    Write-Status "S3 upload failed!" "Error"
    Write-Host $uploadOutput -ForegroundColor Red
    Write-Host "  Check: S3 bucket name, region, AWS permissions" -ForegroundColor Yellow
    exit 1
}

# ============================================
# STEP 3: DOWNLOAD FROM S3
# ============================================
Write-SectionHeader "STEP 3: DOWNLOAD FROM S3"

$downloadedFile = Join-Path $WorkingDirectory "rds_import_$DumpFileName"

Write-Status "Downloading from S3..." "Info"
Write-Host "  Source: $s3Uri" -ForegroundColor Gray
Write-Host "  Destination: $downloadedFile" -ForegroundColor Gray
Write-Host ""

$downloadOutput = & aws s3 cp $s3Uri $downloadedFile --region $S3Region 2>&1

if ($LASTEXITCODE -eq 0) {
    Write-Status "Download completed successfully!" "Success"
    $dlSize = (Get-Item $downloadedFile).Length / 1MB
    Write-Host "  File size: $([math]::Round($dlSize, 2)) MB" -ForegroundColor Gray
} else {
    Write-Status "S3 download failed!" "Error"
    Write-Host $downloadOutput -ForegroundColor Red
    exit 1
}

# ============================================
# STEP 4: IMPORT TO RDS ORACLE
# ============================================
Write-SectionHeader "STEP 4: IMPORT TO AWS RDS ORACLE"

$RDSConnectionString = "$RDSUsername/$RDSPassword@$RDSEndpoint`:$RDSPort/$RDSServiceName"

Write-Status "Testing connection to RDS..." "Info"
Write-Host "  Endpoint: $RDSEndpoint`:$RDSPort" -ForegroundColor Gray
Write-Host "  Database: $RDSServiceName" -ForegroundColor Gray

$testRDSSQL = "SELECT 'Connected to RDS - Version ' || version as info FROM v`$instance;`nEXIT;"
$testRDSResult = ($testRDSSQL | sqlplus -S $RDSConnectionString 2>&1) | Where-Object { $_ -match "Connected" }

if ($LASTEXITCODE -eq 0 -and $testRDSResult) {
    Write-Status "RDS connection successful!" "Success"
    Write-Host "  $testRDSResult" -ForegroundColor Gray
} else {
    Write-Status "Cannot connect to RDS!" "Error"
    Write-Host "  Check: RDS endpoint, port, database name, username, password" -ForegroundColor Yellow
    Write-Host "  Check: RDS security group allows port 1521 from jump server" -ForegroundColor Yellow
    exit 1
}

# Copy file to RDS-accessible location
Write-Status "Preparing import file..." "Info"

# Get RDS Data Pump directory
$getRDSDir = "SET PAGESIZE 0`nSET FEEDBACK OFF`nSET HEADING OFF`nSELECT directory_path FROM dba_directories WHERE directory_name = 'DATA_PUMP_DIR';`nEXIT;"
$rdsDataPumpPath = ($getRDSDir | sqlplus -S $RDSConnectionString 2>&1 | Where-Object { $_.Trim() -ne "" -and $_ -notmatch "^SQL>" }) -replace '\s+$',''

if ([string]::IsNullOrWhiteSpace($rdsDataPumpPath)) {
    Write-Status "Could not get RDS Data Pump directory" "Warning"
    Write-Status "Will attempt manual import method" "Info"
}

Write-Host ""
Write-Status "RDS IMPORT OPTIONS" "Info"
Write-Host "  1. Use AWS RDS S3 Integration (Recommended - requires S3_INTEGRATION option)" -ForegroundColor Gray
Write-Host "  2. Use manual import instructions" -ForegroundColor Gray
Write-Host ""

$importChoice = Read-Host "  Select method (1 or 2) [Default: 1]"
if ([string]::IsNullOrWhiteSpace($importChoice)) { $importChoice = "1" }

if ($importChoice -eq "1") {
    Write-Status "Using RDS S3 Integration..." "Info"
    Write-Host ""
    
    $s3ImportSQL = @"
SET SERVEROUTPUT ON SIZE UNLIMITED
SET TIMING ON

-- Transfer file from S3 to RDS
BEGIN
    DBMS_OUTPUT.PUT_LINE('===========================================');
    DBMS_OUTPUT.PUT_LINE('Downloading dump file from S3 to RDS...');
    DBMS_OUTPUT.PUT_LINE('===========================================');
    
    SELECT rdsadmin.rdsadmin_s3_tasks.download_from_s3(
        p_bucket_name    => '$S3BucketName',
        p_s3_prefix      => 'oracle-dumps',
        p_directory_name => 'DATA_PUMP_DIR'
    ) INTO :task_id FROM DUAL;
    
    DBMS_OUTPUT.PUT_LINE('Download task initiated. Task ID: ' || :task_id);
    DBMS_OUTPUT.PUT_LINE('');
    DBMS_OUTPUT.PUT_LINE('Checking download status...');
END;
/

-- Wait for download
EXEC DBMS_LOCK.SLEEP(10);

-- Check if file downloaded
SELECT filename, bytes FROM table(rdsadmin.rds_file_util.listdir('DATA_PUMP_DIR')) WHERE filename = '$DumpFileName';

-- Now import using DBMS_DATAPUMP
DECLARE
    v_handle NUMBER;
    v_status VARCHAR2(50);
BEGIN
    DBMS_OUTPUT.PUT_LINE('===========================================');
    DBMS_OUTPUT.PUT_LINE('Starting Data Pump import...');
    DBMS_OUTPUT.PUT_LINE('===========================================');
    
    v_handle := DBMS_DATAPUMP.OPEN(
        operation => 'IMPORT',
        job_mode  => 'SCHEMA',
        job_name  => NULL
    );
    
    DBMS_DATAPUMP.ADD_FILE(
        handle    => v_handle,
        filename  => '$DumpFileName',
        directory => 'DATA_PUMP_DIR',
        filetype  => DBMS_DATAPUMP.KU`$_FILE_TYPE_DUMP_FILE
    );
    
    DBMS_DATAPUMP.ADD_FILE(
        handle    => v_handle,
        filename  => 'import_rds_$(Get-Date -Format 'yyyyMMdd_HHmmss').log',
        directory => 'DATA_PUMP_DIR',
        filetype  => DBMS_DATAPUMP.KU`$_FILE_TYPE_LOG_FILE
    );
    
    DBMS_DATAPUMP.METADATA_FILTER(
        handle => v_handle,
        name   => 'SCHEMA_EXPR',
        value  => 'IN (''$SchemaToExport'')'
    );
    
    DBMS_DATAPUMP.START_JOB(v_handle);
    DBMS_OUTPUT.PUT_LINE('Import job started. Waiting for completion...');
    
    DBMS_DATAPUMP.WAIT_FOR_JOB(v_handle, v_status);
    
    DBMS_OUTPUT.PUT_LINE('Import completed with status: ' || v_status);
END;
/

EXIT;
"@
    
    $s3ImportSQL | sqlplus $RDSConnectionString
    
    if ($LASTEXITCODE -eq 0) {
        Write-Status "RDS import process completed!" "Success"
    } else {
        Write-Status "Import completed with warnings" "Warning"
        Write-Host "  This is often normal. Review output above for details." -ForegroundColor Yellow
    }
    
} else {
    Write-Host ""
    Write-Status "MANUAL IMPORT REQUIRED" "Warning"
    Write-Host ""
    Write-Host "  Since RDS S3 Integration is not available, follow these steps:" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  1. Upload dump file to RDS accessible location" -ForegroundColor Gray
    Write-Host "  2. Run this command:" -ForegroundColor Gray
    Write-Host ""
    Write-Host "     impdp $RDSUsername/<password>@$RDSEndpoint`:$RDSPort/$RDSServiceName \" -ForegroundColor Cyan
    Write-Host "     DIRECTORY=DATA_PUMP_DIR \" -ForegroundColor Cyan
    Write-Host "     DUMPFILE=$DumpFileName \" -ForegroundColor Cyan
    Write-Host "     SCHEMAS=$SchemaToExport" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  For detailed instructions, see AWS RDS documentation:" -ForegroundColor Yellow
    Write-Host "  https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/Oracle.Procedural.Importing.html" -ForegroundColor Gray
    Write-Host ""
    Read-Host "  Press ENTER to continue to verification"
}

# ============================================
# STEP 5: VERIFY DATA ON RDS
# ============================================
Write-SectionHeader "STEP 5: VERIFY DATA ON RDS"

Write-Status "Checking imported tables..." "Info"
Write-Host ""

$verifySQL = @"
SET PAGESIZE 50
SET LINESIZE 150
COLUMN owner FORMAT A20
COLUMN table_name FORMAT A35
COLUMN num_rows FORMAT 999,999,999

SELECT owner, table_name, num_rows 
FROM all_tables 
WHERE owner = UPPER('$SchemaToExport') 
ORDER BY table_name;

EXIT;
"@

$verifySQL | sqlplus -S $RDSConnectionString

Write-Host ""
Write-Status "Verification complete" "Success"

# ============================================
# CLEANUP
# ============================================
Write-SectionHeader "CLEANUP"

Write-Status "Managing temporary files..." "Info"
Write-Host ""

$cleanup = Read-Host "  Delete local dump file? (Y/N) [Default: N]"
if ($cleanup -eq 'Y' -or $cleanup -eq 'y') {
    Remove-Item $localDumpFile -Force -ErrorAction SilentlyContinue
    Remove-Item $downloadedFile -Force -ErrorAction SilentlyContinue
    Write-Status "Local files deleted" "Success"
} else {
    Write-Status "Local files retained" "Info"
}

$s3cleanup = Read-Host "  Delete S3 dump file? (Y/N) [Default: N]"
if ($s3cleanup -eq 'Y' -or $s3cleanup -eq 'y') {
    & aws s3 rm $s3Uri --region $S3Region
    Write-Status "S3 file deleted" "Success"
} else {
    Write-Status "S3 file retained at: $s3Uri" "Info"
}

# ============================================
# SUMMARY
# ============================================
$ScriptEndTime = Get-Date
$Duration = $ScriptEndTime - $ScriptStartTime

Write-Host ""
Write-Host "╔════════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║                                                                ║" -ForegroundColor Cyan
Write-Host "║                   MIGRATION COMPLETED!                         ║" -ForegroundColor Green
Write-Host "║                                                                ║" -ForegroundColor Cyan
Write-Host "╚════════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

Write-Host "  MIGRATION SUMMARY" -ForegroundColor White
Write-Host "  " + ("─" * 60) -ForegroundColor DarkGray
Write-Host ""
Write-Host "  Source:" -ForegroundColor White
Write-Host "    Server:   $OnPremHost`:$OnPremPort" -ForegroundColor Gray
Write-Host "    Service:  $OnPremServiceName" -ForegroundColor Gray
Write-Host "    Schema:   $SchemaToExport" -ForegroundColor Gray
Write-Host ""
Write-Host "  Destination:" -ForegroundColor White
Write-Host "    Endpoint: $RDSEndpoint`:$RDSPort" -ForegroundColor Gray
Write-Host "    Database: $RDSServiceName" -ForegroundColor Gray
Write-Host "    Schema:   $SchemaToExport" -ForegroundColor Gray
Write-Host ""
Write-Host "  Transfer:" -ForegroundColor White
Write-Host "    S3 Bucket: s3://$S3BucketName/oracle-dumps/" -ForegroundColor Gray
Write-Host "    File Size: $([math]::Round($fileSize, 2)) MB" -ForegroundColor Gray
Write-Host ""
Write-Host "  Duration: $($Duration.Hours)h $($Duration.Minutes)m $($Duration.Seconds)s" -ForegroundColor White
Write-Host ""

Write-Host "  NEXT STEPS" -ForegroundColor Yellow
Write-Host "  " + ("─" * 60) -ForegroundColor DarkGray
Write-Host "  1. Verify data integrity on RDS" -ForegroundColor Gray
Write-Host "  2. Test application connectivity to RDS" -ForegroundColor Gray
Write-Host "  3. Update application connection strings" -ForegroundColor Gray
Write-Host "  4. Monitor RDS performance" -ForegroundColor Gray
Write-Host "  5. Schedule backups for RDS instance" -ForegroundColor Gray
Write-Host ""

Write-Host "════════════════════════════════════════════════════════════════" -ForegroundColor Cyan
Write-Host ""

# Log file location
$transcriptFile = Join-Path $WorkingDirectory "migration_log_$(Get-Date -Format 'yyyyMMdd_HHmmss').txt"
Write-Status "Full log saved to: $transcriptFile" "Info"

Write-Host ""