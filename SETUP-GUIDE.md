# Quick Setup Guide

##  Get Started in 5 Minutes

### Step 1: Download the Script

```powershell
git clone https://github.com/yourusername/oracle-rds-migration.git
cd oracle-rds-migration
```

### Step 2: Edit Configuration

Open `Migrate-OracleToRDS.ps1` in a text editor and update lines 20-40:

```powershell
# Your On-Premises Oracle
$OnPremHost = "192.168.1.100"              # ← Your on-prem IP
$OnPremServiceName = "ORCL"                # ← Your service name
$OnPremUsername = "system"                 # ← Your username
$OnPremPassword = "YourPassword"           # ← Your password
$SchemaToExport = "MYSCHEMA"               # ← Schema to migrate

# Your AWS RDS Oracle
$RDSEndpoint = "mydb.xxx.rds.amazonaws.com"  # ← From AWS Console
$RDSUsername = "admin"                     # ← RDS username
$RDSPassword = "YourRDSPassword"           # ← RDS password

# Your S3 Bucket
$S3BucketName = "my-oracle-bucket"         # ← S3 bucket name
$S3Region = "us-east-1"                    # ← S3 region

# Working Directory
$WorkingDirectory = "D:\OracleMigration"   # ← Drive with free space
```

### Step 3: Run the Script

```powershell
# Navigate to script location
cd C:\path\to\script

# Run it
.\Migrate-OracleToRDS.ps1
```

That's it! The script will handle the rest.

---

##  What Information Do You Need?

Before running, gather these details:

###  On-Premises Oracle
- [ ] Server IP/hostname
- [ ] Port (usually 1521)
- [ ] Service Name (run: `SELECT name FROM v$database;`)
- [ ] Username with export privileges (system or DBA)
- [ ] Password

###  AWS RDS Oracle
- [ ] RDS Endpoint (from AWS Console → RDS → your instance)
- [ ] Port (usually 1521)
- [ ] Database name
- [ ] Master username (usually "admin")
- [ ] Master password

###  AWS S3
- [ ] S3 bucket name
- [ ] AWS region (e.g., us-east-1)

###  AWS CLI Configured
```powershell
aws configure
# Enter: Access Key, Secret Key, Region, Output format
```

---

##  Finding Your Configuration Values

### How to find On-Prem Service Name:
```sql
sqlplus / as sysdba
SELECT name FROM v$database;
SELECT instance_name FROM v$instance;
```

### How to find RDS Endpoint:
1. Go to AWS Console
2. Navigate to RDS → Databases
3. Click your instance
4. Copy the "Endpoint" under "Connectivity & security"
   - Example: `mydb.c9akciq32.us-east-1.rds.amazonaws.com`

### How to find S3 Region:
1. Go to AWS Console
2. Navigate to S3
3. Click your bucket
4. Check "AWS Region" in Properties tab

---

##  Pre-Flight Checklist

Before running the script, verify:

```powershell
# Test Oracle Client
expdp help=y
impdp help=y

# Test AWS CLI
aws --version
aws s3 ls

# Test on-prem connection
sqlplus system/password@onprem-host:1521/ORCL

# Test RDS connection
sqlplus admin/password@rds-endpoint:1521/ORCL

# Test S3 access
aws s3 ls s3://your-bucket-name

# Check disk space
Get-PSDrive -PSProvider FileSystem
```

All tests should succeed before running the migration.

---


##  Success Criteria

After running the script, you should see:

```
╔════════════════════════════════════════════════════════════════╗
║                                                                ║
║                   MIGRATION COMPLETED!                         ║
║                                                                ║
╚════════════════════════════════════════════════════════════════╝

  MIGRATION SUMMARY
  ────────────────────────────────────────────────────────────

  Source:
    Server:   192.168.1.100:1521
    Schema:   MYSCHEMA

  Destination:
    Endpoint: mydb.xxx.rds.amazonaws.com:1521
    Schema:   MYSCHEMA

  Duration: 0h 15m 30s
```

Then verify your data on RDS!

---

**Ready to migrate? Follow the 3 steps above!** 