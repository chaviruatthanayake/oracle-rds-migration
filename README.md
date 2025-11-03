# Oracle Database Migration: On-Premises to AWS RDS

This repository contains a PowerShell script to migrate Oracle databases from on-premises servers to AWS RDS Oracle instances via S3.


##  Overview

This script automates the following migration workflow:

1. **Connect** from Windows machine to Linux server (where Oracle runs) via SSH
2. **Export** Oracle database on Linux server using Data Pump (`expdp`)
3. **Save** dump file to NAS partition mounted on Linux server
4. **Upload** dump file from Linux/NAS to AWS S3 bucket
5. **Download** to RDS using S3 integration
6. **Import** to AWS RDS Oracle instance
7. **Verify** data integrity on RDS

**Architecture:**
```
┌──────────────┐    SSH    ┌─────────────────────┐
│   Windows    │ ────────► │   Linux Server      │
│   Machine    │           │                     │
│ (Run Script) │           │  - Oracle Database  │
└──────────────┘           │  - NAS Mounted      │
                           └─────────────────────┘
                                     │
                                     │ Upload
                                     ▼
                           ┌─────────────────────┐
                           │      AWS S3         │
                           │      Bucket         │
                           └─────────────────────┘
                                     │
                                     │ Download (S3 Integration)
                                     ▼
                           ┌─────────────────────┐
                           │    AWS RDS Oracle   │
                           └─────────────────────┘
```

---

##  Prerequisites

### 1. Windows Machine Requirements

The script must run on a Windows machine with the following installed:

#### **Oracle Client**
- Download: [Oracle Instant Client](https://www.oracle.com/database/technologies/instant-client/downloads.html)
- Required components: Basic Package + SQL*Plus + Tools (includes Data Pump)
- Add Oracle bin directory to system PATH

**Verify installation:**
```powershell
expdp help=y
impdp help=y
sqlplus /nolog
```

#### **AWS CLI**
- Download: [AWS CLI for Windows](https://aws.amazon.com/cli/)
- Or install via: `winget install Amazon.AWSCLI`

**Verify installation:**
```powershell
aws --version
```

#### **PowerShell**
- Version 5.1 or higher (pre-installed on Windows 10/11)

**Verify version:**
```powershell
$PSVersionTable.PSVersion
```

### 2. Network Connectivity

Ensure the Windows machine can connect to:
-  Linux server via SSH (port 22)
-  AWS RDS Oracle instance (port 1521)
-  AWS S3 (HTTPS/443)

The Linux server must have:
-  Oracle Database installed and running
-  NAS mounted and accessible
-  AWS CLI installed (or script will attempt to install)

**Test connectivity:**
````powershell
# Test SSH to Linux server
Test-NetConnection -ComputerName  -Port 22

# Test RDS Oracle
Test-NetConnection -ComputerName  -Port 1521
````

### 3. Database Permissions

#### **On-Premises Oracle:**
- User with `DATAPUMP_EXP_FULL_DATABASE` role or `EXP_FULL_DATABASE` privilege
- Or schema owner with `SELECT` privileges

#### **AWS RDS Oracle:**
- Master user account (usually `admin`)
- Or user with `DATAPUMP_IMP_FULL_DATABASE` role

### 4. AWS Configuration

#### **S3 Bucket:**
- Create an S3 bucket in your preferred region
- Note the bucket name and region

#### **IAM Credentials:**
- AWS Access Key ID with S3 read/write permissions
- AWS Secret Access Key

**Configure AWS CLI:**
```powershell
aws configure
# Enter: Access Key ID, Secret Access Key, Region, Output format (json)
```

**Verify S3 access:**
```powershell
aws s3 ls s3://your-bucket-name
```

### 5. Disk Space

Ensure sufficient disk space on jump server:
- Minimum: **2x** the size of your database dump file
- Recommended: **3x** for safety

**Check available space:**
```powershell
Get-PSDrive -PSProvider FileSystem
```

---

##  Quick Start

### Step 1: Download the Script

```powershell
# Clone this repository
git clone https://github.com/yourusername/oracle-rds-migration.git
cd oracle-rds-migration

# Or download the script directly
Invoke-WebRequest -Uri "https://raw.githubusercontent.com/yourusername/oracle-rds-migration/main/Migrate-OracleToRDS.ps1" -OutFile "Migrate-OracleToRDS.ps1"
```

### Step 2: Configure the Script

Open `Migrate-OracleToRDS.ps1` in a text editor (Notepad, VS Code, etc.) and update the **CONFIGURATION SECTION** at the top of the file.

### Step 3: Run the Script

```powershell
# Navigate to script directory
cd C:\path\to\script

# Run the migration script
.\Migrate-OracleToRDS.ps1
```

---

##  Configuration

Edit the **CONFIGURATION SECTION** in `Migrate-OracleToRDS.ps1`:

### 1. On-Premises Oracle Database

```powershell
# On-Prem Oracle Configuration
$OnPremHost = "192.168.1.100"           # IP or hostname of on-prem server
$OnPremPort = "1521"                     # Default Oracle port
$OnPremServiceName = "ORCL"              # Service name or SID
$OnPremUsername = "system"               # User with export privileges
$OnPremPassword = "YourPassword123"      # Password
$SchemaToExport = "MYSCHEMA"             # Schema name to migrate
```

**How to find your Service Name:**
```sql
-- Connect to your on-prem database
sqlplus system/password@hostname:1521/ORCL

-- Run this query
SELECT instance_name, host_name FROM v$instance;
SELECT name FROM v$database;
```

### 2. AWS RDS Oracle Database

```powershell
# RDS Oracle Configuration
$RDSEndpoint = "mydb.c9akciq32.us-east-1.rds.amazonaws.com"  # RDS endpoint from AWS Console
$RDSPort = "1521"                        # Default Oracle port
$RDSServiceName = "ORCL"                 # RDS database name
$RDSUsername = "admin"                   # RDS master username
$RDSPassword = "YourRDSPassword123"      # RDS master password
```

**How to find your RDS Endpoint:**
1. Go to AWS Console → RDS → Databases
2. Click on your RDS instance
3. Copy the "Endpoint" under "Connectivity & security"

### 3. AWS S3 Configuration

```powershell
# AWS S3 Configuration
$S3BucketName = "my-oracle-migration-bucket"  # Your S3 bucket name
$S3Region = "us-east-1"                       # S3 bucket region
```

**Supported AWS Regions:**
- `us-east-1` (N. Virginia)
- `us-west-2` (Oregon)
- `eu-west-1` (Ireland)
- `ap-south-1` (Mumbai)
- [Full list](https://docs.aws.amazon.com/general/latest/gr/rande.html#s3_region)

### 4. Working Directory

```powershell
# Working Directory on Jump Server
$WorkingDirectory = "D:\OracleMigration"  # Path with sufficient disk space
```

** Important:** Ensure this drive has enough free space (2-3x your database size)

---

##  Running the Migration

### Option 1: Interactive Execution

```powershell
# Run the script
.\Migrate-OracleToRDS.ps1

# The script will:
# 1. Test connections
# 2. Export from on-prem
# 3. Upload to S3
# 4. Download from S3
# 5. Import to RDS
# 6. Verify data
```

### Option 2: Scheduled Execution

To run the migration during off-peak hours:

```powershell
# Create a scheduled task
$action = New-ScheduledTaskAction -Execute "PowerShell.exe" -Argument "-File C:\path\to\Migrate-OracleToRDS.ps1"
$trigger = New-ScheduledTaskTrigger -Once -At "2:00 AM"
Register-ScheduledTask -TaskName "Oracle_Migration" -Action $action -Trigger $trigger
```

### Option 3: Run with Logging

```powershell
# Run with transcript logging
.\Migrate-OracleToRDS.ps1 | Tee-Object -FilePath "migration_log_$(Get-Date -Format 'yyyyMMdd_HHmmss').txt"
```

---

##  What the Script Does

### Step 1: Connection Testing
- Tests connectivity to on-prem Oracle
- Tests connectivity to RDS Oracle
- Verifies AWS CLI configuration

### Step 2: Export from On-Premises
```
Export: Release 21.0.0.0.0 - Production
Starting "SYSTEM"."SYS_EXPORT_SCHEMA_01"
Processing object type SCHEMA_EXPORT/TABLE/TABLE_DATA
...
Job "SYSTEM"."SYS_EXPORT_SCHEMA_01" successfully completed
```

### Step 3: Upload to S3
```
Uploading to s3://bucket-name/oracle-dumps/export.dmp
Upload completed successfully!
File verified in S3
```

### Step 4: Download from S3
```
Downloading from s3://bucket-name/oracle-dumps/export.dmp
Download completed successfully!
Downloaded file: 250.5 MB
```

### Step 5: Import to RDS
```
Import: Release 21.0.0.0.0 - Production
Starting "ADMIN"."SYS_IMPORT_FULL_01"
Processing object type SCHEMA_EXPORT/TABLE/TABLE
...
Job "ADMIN"."SYS_IMPORT_FULL_01" successfully completed
```

### Step 6: Verification
```
Tables in RDS schema:
OWNER          TABLE_NAME               NUM_ROWS
-------------- ----------------------  ---------
MYSCHEMA       CUSTOMERS                   15000
MYSCHEMA       ORDERS                     125000
MYSCHEMA       PRODUCTS                     5000
```

---

##  Pre-Migration Checklist

- [ ] Jump server meets all prerequisites
- [ ] Oracle Client installed and in PATH
- [ ] AWS CLI installed and configured
- [ ] On-prem Oracle credentials verified
- [ ] RDS Oracle credentials verified
- [ ] S3 bucket created and accessible
- [ ] Network connectivity tested (on-prem, RDS, S3)
- [ ] Sufficient disk space on jump server (3x database size)
- [ ] Script configuration updated with correct values
- [ ] Test connection to on-prem: `sqlplus user/pass@host:1521/service`
- [ ] Test connection to RDS: `sqlplus user/pass@rds-endpoint:1521/db`
- [ ] Test AWS S3 access: `aws s3 ls s3://bucket-name`
- [ ] Backup existing data (if any) on RDS
- [ ] Schedule migration during maintenance window
- [ ] Notify stakeholders of migration timeline

---

**Additional Resources:**
- [Oracle Data Pump Documentation](https://docs.oracle.com/en/database/oracle/oracle-database/21/sutil/oracle-data-pump-overview.html)
- [AWS RDS Oracle Documentation](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/CHAP_Oracle.html)
- [AWS CLI S3 Commands](https://docs.aws.amazon.com/cli/latest/reference/s3/)

---

##  License

This script is provided as-is for database migration purposes. Use at your own risk.

---

##  Important Notes

1. **Always test in a non-production environment first**
2. **Backup your data before migration**
3. **Schedule migrations during maintenance windows**
4. **Monitor RDS performance after migration**
5. **Update application connection strings to point to RDS**
6. **Keep the dump files until you verify the migration**
7. **Review and test all database objects after import**

---

**Ready to migrate? Follow the Quick Start guide above!** 