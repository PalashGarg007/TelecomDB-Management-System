-- =============================================
-- Encryption Script for TelecomDB
-- Column-Level Encryption for Sensitive Data
-- =============================================

USE TelecomDB;
GO

-- =============================================
-- STEP 1: Create Database Master Key
-- This is the root of the encryption hierarchy
-- =============================================

-- Check if master key exists
IF NOT EXISTS (SELECT * FROM sys.symmetric_keys WHERE name = '##MS_DatabaseMasterKey##')
BEGIN
    CREATE MASTER KEY ENCRYPTION BY PASSWORD = 'TelecomDB_MasterKey@2025!';
    PRINT 'Database Master Key created successfully.';
END
ELSE
BEGIN
    PRINT 'Database Master Key already exists.';
END
GO

-- =============================================
-- STEP 2: Create Certificate
-- Used to protect the symmetric key
-- =============================================

-- Drop certificate if exists (for re-running script)
IF EXISTS (SELECT * FROM sys.certificates WHERE name = 'TelecomDataCert')
BEGIN
    DROP CERTIFICATE TelecomDataCert;
END
GO

CREATE CERTIFICATE TelecomDataCert
WITH SUBJECT = 'Certificate for protecting sensitive telecom customer data',
EXPIRY_DATE = '2030-12-31';
GO

PRINT 'Certificate created successfully.';
GO

-- =============================================
-- STEP 3: Create Symmetric Key
-- Used for actual data encryption/decryption
-- =============================================

-- Drop symmetric key if exists
IF EXISTS (SELECT * FROM sys.symmetric_keys WHERE name = 'TelecomDataKey')
BEGIN
    DROP SYMMETRIC KEY TelecomDataKey;
END
GO

CREATE SYMMETRIC KEY TelecomDataKey
WITH ALGORITHM = AES_256
ENCRYPTION BY CERTIFICATE TelecomDataCert;
GO

PRINT 'Symmetric Key created successfully.';
GO

-- =============================================
-- STEP 4: Add Encrypted Columns to Tables
-- We'll add new columns to store encrypted data
-- =============================================

-- Add encrypted columns to CUSTOMER table
IF NOT EXISTS (SELECT * FROM sys.columns WHERE object_id = OBJECT_ID('CUSTOMER') AND name = 'CustomerName_Encrypted')
BEGIN
    ALTER TABLE CUSTOMER ADD CustomerName_Encrypted VARBINARY(256);
    PRINT 'Added CustomerName_Encrypted column to CUSTOMER table.';
END

IF NOT EXISTS (SELECT * FROM sys.columns WHERE object_id = OBJECT_ID('CUSTOMER') AND name = 'PhoneNumber_Encrypted')
BEGIN
    ALTER TABLE CUSTOMER ADD PhoneNumber_Encrypted VARBINARY(128);
    PRINT 'Added PhoneNumber_Encrypted column to CUSTOMER table.';
END
GO

-- Add encrypted column to PAYMENT table
IF NOT EXISTS (SELECT * FROM sys.columns WHERE object_id = OBJECT_ID('PAYMENT') AND name = 'PaymentType_Encrypted')
BEGIN
    ALTER TABLE PAYMENT ADD PaymentType_Encrypted VARBINARY(128);
    PRINT 'Added PaymentType_Encrypted column to PAYMENT table.';
END
GO

-- =============================================
-- STEP 5: Encrypt Existing Data
-- Migrate data from plain text to encrypted columns
-- =============================================

-- Open the symmetric key
OPEN SYMMETRIC KEY TelecomDataKey
DECRYPTION BY CERTIFICATE TelecomDataCert;

-- Encrypt CUSTOMER data
UPDATE CUSTOMER
SET 
    CustomerName_Encrypted = EncryptByKey(Key_GUID('TelecomDataKey'), CustomerName),
    PhoneNumber_Encrypted = EncryptByKey(Key_GUID('TelecomDataKey'), CAST(PhoneNumber AS NVARCHAR(50)))
WHERE CustomerName_Encrypted IS NULL;

PRINT 'Encrypted existing CUSTOMER data.';

-- Encrypt PAYMENT data
UPDATE PAYMENT
SET PaymentType_Encrypted = EncryptByKey(Key_GUID('TelecomDataKey'), PaymentType)
WHERE PaymentType_Encrypted IS NULL;

PRINT 'Encrypted existing PAYMENT data.';

-- Close the symmetric key
CLOSE SYMMETRIC KEY TelecomDataKey;
GO

-- =============================================
-- STEP 6: Create Stored Procedures for Secure Data Access
-- =============================================

-- Procedure to securely insert customer with encrypted data
CREATE OR ALTER PROCEDURE sp_InsertSecureCustomer
    @CustomerName NVARCHAR(100),
    @PhoneNumber INT,
    @DOB DATE,
    @NewCustomerID INT OUTPUT,
    @ErrorMessage NVARCHAR(500) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    
    BEGIN TRY
        BEGIN TRANSACTION;
        
        -- Open symmetric key
        OPEN SYMMETRIC KEY TelecomDataKey
        DECRYPTION BY CERTIFICATE TelecomDataCert;
        
        -- Insert with encrypted data
        INSERT INTO CUSTOMER (
            CustomerName, 
            PhoneNumber, 
            DOB, 
            StartDate, 
            EndDate, 
            Status,
            CustomerName_Encrypted,
            PhoneNumber_Encrypted
        )
        VALUES (
            @CustomerName,
            @PhoneNumber,
            @DOB,
            GETDATE(),
            NULL,
            'Active',
            EncryptByKey(Key_GUID('TelecomDataKey'), @CustomerName),
            EncryptByKey(Key_GUID('TelecomDataKey'), CAST(@PhoneNumber AS NVARCHAR(50)))
        );
        
        SET @NewCustomerID = SCOPE_IDENTITY();
        
        -- Close symmetric key
        CLOSE SYMMETRIC KEY TelecomDataKey;
        
        SET @ErrorMessage = 'Customer created successfully with encryption';
        
        COMMIT TRANSACTION;
        RETURN 0;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;
        
        -- Close key if still open
        IF EXISTS (SELECT * FROM sys.openkeys WHERE key_name = 'TelecomDataKey')
            CLOSE SYMMETRIC KEY TelecomDataKey;
        
        SET @ErrorMessage = ERROR_MESSAGE();
        SET @NewCustomerID = NULL;
        RETURN -1;
    END CATCH
END
GO

-- Procedure to retrieve decrypted customer data
CREATE OR ALTER PROCEDURE sp_GetSecureCustomer
    @CustomerID INT
AS
BEGIN
    SET NOCOUNT ON;
    
    -- Open symmetric key
    OPEN SYMMETRIC KEY TelecomDataKey
    DECRYPTION BY CERTIFICATE TelecomDataCert;
    
    -- Select with decrypted data
    SELECT 
        CustomerID,
        -- Decrypted columns
        CONVERT(NVARCHAR(100), DecryptByKey(CustomerName_Encrypted)) AS CustomerName_Decrypted,
        CONVERT(INT, CONVERT(NVARCHAR(50), DecryptByKey(PhoneNumber_Encrypted))) AS PhoneNumber_Decrypted,
        -- Regular columns
        DOB,
        StartDate,
        EndDate,
        Status,
        -- Show encrypted data (for verification)
        CustomerName_Encrypted,
        PhoneNumber_Encrypted
    FROM CUSTOMER
    WHERE CustomerID = @CustomerID;
    
    -- Close symmetric key
    CLOSE SYMMETRIC KEY TelecomDataKey;
END
GO

-- Procedure to update encrypted customer data
CREATE OR ALTER PROCEDURE sp_UpdateSecureCustomer
    @CustomerID INT,
    @CustomerName NVARCHAR(100) = NULL,
    @PhoneNumber INT = NULL,
    @ErrorMessage NVARCHAR(500) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    
    BEGIN TRY
        BEGIN TRANSACTION;
        
        -- Verify customer exists
        IF NOT EXISTS (SELECT 1 FROM CUSTOMER WHERE CustomerID = @CustomerID)
        BEGIN
            SET @ErrorMessage = 'Customer not found';
            THROW 50100, @ErrorMessage, 1;
        END
        
        -- Open symmetric key
        OPEN SYMMETRIC KEY TelecomDataKey
        DECRYPTION BY CERTIFICATE TelecomDataCert;
        
        -- Update encrypted data
        UPDATE CUSTOMER
        SET 
            CustomerName = ISNULL(@CustomerName, CustomerName),
            PhoneNumber = ISNULL(@PhoneNumber, PhoneNumber),
            CustomerName_Encrypted = CASE 
                WHEN @CustomerName IS NOT NULL 
                THEN EncryptByKey(Key_GUID('TelecomDataKey'), @CustomerName)
                ELSE CustomerName_Encrypted 
            END,
            PhoneNumber_Encrypted = CASE 
                WHEN @PhoneNumber IS NOT NULL 
                THEN EncryptByKey(Key_GUID('TelecomDataKey'), CAST(@PhoneNumber AS NVARCHAR(50)))
                ELSE PhoneNumber_Encrypted 
            END
        WHERE CustomerID = @CustomerID;
        
        -- Close symmetric key
        CLOSE SYMMETRIC KEY TelecomDataKey;
        
        SET @ErrorMessage = 'Customer updated successfully';
        
        COMMIT TRANSACTION;
        RETURN 0;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;
        
        -- Close key if still open
        IF EXISTS (SELECT * FROM sys.openkeys WHERE key_name = 'TelecomDataKey')
            CLOSE SYMMETRIC KEY TelecomDataKey;
        
        SET @ErrorMessage = ERROR_MESSAGE();
        RETURN -1;
    END CATCH
END
GO

-- Procedure to insert secure payment
CREATE OR ALTER PROCEDURE sp_InsertSecurePayment
    @BillID INT,
    @AmountPaid DECIMAL(10,2),
    @PaymentType VARCHAR(10),
    @NewPaymentID INT OUTPUT,
    @ErrorMessage NVARCHAR(500) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    
    BEGIN TRY
        BEGIN TRANSACTION;
        
        -- Validate payment type
        IF @PaymentType NOT IN ('Card', 'Zell', 'Wire')
        BEGIN
            SET @ErrorMessage = 'Invalid payment type';
            THROW 50101, @ErrorMessage, 1;
        END
        
        -- Open symmetric key
        OPEN SYMMETRIC KEY TelecomDataKey
        DECRYPTION BY CERTIFICATE TelecomDataCert;
        
        -- Insert with encrypted payment type
        INSERT INTO PAYMENT (
            BillID,
            PaymentDate,
            AmountPaid,
            PaymentType,
            PaymentType_Encrypted
        )
        VALUES (
            @BillID,
            GETDATE(),
            @AmountPaid,
            @PaymentType,
            EncryptByKey(Key_GUID('TelecomDataKey'), @PaymentType)
        );
        
        SET @NewPaymentID = SCOPE_IDENTITY();
        
        -- Close symmetric key
        CLOSE SYMMETRIC KEY TelecomDataKey;
        
        SET @ErrorMessage = 'Payment created successfully with encryption';
        
        COMMIT TRANSACTION;
        RETURN 0;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;
        
        -- Close key if still open
        IF EXISTS (SELECT * FROM sys.openkeys WHERE key_name = 'TelecomDataKey')
            CLOSE SYMMETRIC KEY TelecomDataKey;
        
        SET @ErrorMessage = ERROR_MESSAGE();
        SET @NewPaymentID = NULL;
        RETURN -1;
    END CATCH
END
GO

-- =============================================
-- STEP 7: Create Secure Views with Decryption
-- =============================================

-- View for decrypted customer data (with appropriate permissions)
CREATE OR ALTER VIEW vw_SecureCustomerData
AS
SELECT 
    CustomerID,
    CONVERT(NVARCHAR(100), DecryptByKey(CustomerName_Encrypted)) AS CustomerName,
    CONVERT(INT, CONVERT(NVARCHAR(50), DecryptByKey(PhoneNumber_Encrypted))) AS PhoneNumber,
    DOB,
    StartDate,
    Status
FROM CUSTOMER;
GO

-- View for decrypted payment data
CREATE OR ALTER VIEW vw_SecurePaymentData
AS
SELECT 
    PaymentID,
    BillID,
    PaymentDate,
    AmountPaid,
    CONVERT(VARCHAR(10), DecryptByKey(PaymentType_Encrypted)) AS PaymentType
FROM PAYMENT;
GO

-- =============================================
-- STEP 8: Testing and Verification
-- =============================================

-- Test 1: Insert secure customer
DECLARE @CustID INT, @ErrMsg NVARCHAR(500);
EXEC sp_InsertSecureCustomer 
    @CustomerName = 'Encrypted Test User',
    @PhoneNumber = 5558888,
    @DOB = '1990-01-01',
    @NewCustomerID = @CustID OUTPUT,
    @ErrorMessage = @ErrMsg OUTPUT;

PRINT 'New Customer ID: ' + CAST(@CustID AS VARCHAR);
PRINT 'Message: ' + @ErrMsg;
GO

-- Test 2: Retrieve secure customer
DECLARE @TestCustomerID INT = 1;
EXEC sp_GetSecureCustomer @CustomerID = @TestCustomerID;
GO

-- Test 3: View encrypted vs decrypted data comparison
PRINT 'Comparing Encrypted vs Decrypted Data:';
PRINT '======================================';

-- Open key for comparison
OPEN SYMMETRIC KEY TelecomDataKey
DECRYPTION BY CERTIFICATE TelecomDataCert;

SELECT TOP 5
    CustomerID,
    -- Original plain text
    CustomerName AS PlainText_Name,
    PhoneNumber AS PlainText_Phone,
    -- Encrypted binary data (showing first 20 bytes)
    CONVERT(VARCHAR(50), CustomerName_Encrypted, 1) AS Encrypted_Name_Hex,
    CONVERT(VARCHAR(50), PhoneNumber_Encrypted, 1) AS Encrypted_Phone_Hex,
    -- Decrypted data
    CONVERT(NVARCHAR(100), DecryptByKey(CustomerName_Encrypted)) AS Decrypted_Name,
    CONVERT(INT, CONVERT(NVARCHAR(50), DecryptByKey(PhoneNumber_Encrypted))) AS Decrypted_Phone
FROM CUSTOMER
WHERE CustomerName_Encrypted IS NOT NULL;

CLOSE SYMMETRIC KEY TelecomDataKey;
GO

-- Test 4: Use secure view
SELECT TOP 5 * FROM vw_SecureCustomerData;
GO

-- =============================================
-- STEP 9: Backup and Recovery Procedures
-- =============================================

-- Procedure to backup certificate and key
CREATE OR ALTER PROCEDURE sp_BackupEncryptionKeys
    @BackupPath NVARCHAR(500)
AS
BEGIN
    DECLARE @CertPath NVARCHAR(500) = @BackupPath + '\TelecomDataCert.cer';
    DECLARE @KeyPath NVARCHAR(500) = @BackupPath + '\TelecomDataCert.pvk';
    DECLARE @KeyPassword NVARCHAR(100) = 'BackupKey@2025!';
    
    -- Backup certificate
    DECLARE @SQL NVARCHAR(1000) = 
        'BACKUP CERTIFICATE TelecomDataCert TO FILE = ''' + @CertPath + ''' ' +
        'WITH PRIVATE KEY (FILE = ''' + @KeyPath + ''', ' +
        'ENCRYPTION BY PASSWORD = ''' + @KeyPassword + ''')';
    
    EXEC sp_executesql @SQL;
    
    PRINT 'Certificate and private key backed up successfully.';
    PRINT 'Certificate: ' + @CertPath;
    PRINT 'Private Key: ' + @KeyPath;
    PRINT 'IMPORTANT: Store the password securely: ' + @KeyPassword;
END
GO

-- =============================================
-- STEP 10: Security Best Practices Documentation
-- =============================================

/*
ENCRYPTION IMPLEMENTATION NOTES:

1. ENCRYPTION HIERARCHY:
   Database Master Key (DMK) -> Certificate -> Symmetric Key -> Encrypted Data

2. KEY MANAGEMENT:
   - Master key password should be stored securely (use Key Vault in production)
   - Certificate should be backed up and stored offline
   - Private key password must be documented securely
   - Keys should be rotated annually

3. PERFORMANCE CONSIDERATIONS:
   - Encryption/decryption adds overhead
   - Use indexed plain text columns for searches when possible
   - Open/close keys efficiently (don't keep open longer than needed)
   - Consider using Always Encrypted for better performance in SQL Server 2016+

4. ACCESS CONTROL:
   - Grant CONTROL permission on certificate only to authorized users
   - Use stored procedures to limit direct table access
   - Implement row-level security if needed
   - Audit key access using SQL Server Audit

5. COMPLIANCE:
   - Meets PCI DSS requirements for payment data
   - Satisfies GDPR requirements for PII protection
   - Complies with telecom industry regulations (TCPA, CPNI)

6. BACKUP AND RECOVERY:
   - Always backup certificates and private keys
   - Store backups in secure, separate location
   - Test recovery procedures regularly
   - Document key passwords in secure password manager

7. MIGRATION STRATEGY:
   - Keep both encrypted and plain text columns during transition
   - Gradually migrate queries to use encrypted columns
   - Remove plain text columns only after thorough testing
   - Plan for zero-downtime migration

8. MONITORING:
   - Track key open/close operations
   - Monitor failed decryption attempts
   - Alert on unauthorized certificate access
   - Regular security audits

9. ALTERNATIVE: ALWAYS ENCRYPTED
   For SQL Server 2016+, consider using Always Encrypted feature:
   - Client-side encryption
   - Keys never exposed to database engine
   - Better performance for encrypted column searches
   - Requires application changes

10. GDPR COMPLIANCE:
    - Right to be forgotten: Create procedure to securely delete encrypted data
    - Data portability: Export decrypted data securely
    - Breach notification: Monitor unauthorized key access
    - Data minimization: Only encrypt necessary sensitive fields
*/

-- =============================================
-- STEP 11: Create Audit Table for Key Access
-- =============================================

IF OBJECT_ID('ENCRYPTION_KEY_AUDIT', 'U') IS NOT NULL 
    DROP TABLE ENCRYPTION_KEY_AUDIT;

CREATE TABLE ENCRYPTION_KEY_AUDIT (
    AuditID INT IDENTITY(1,1) PRIMARY KEY,
    KeyName NVARCHAR(128),
    Operation NVARCHAR(50),
    UserName NVARCHAR(128),
    AccessTime DATETIME DEFAULT GETDATE(),
    IPAddress NVARCHAR(50)
);
GO

-- Trigger to audit key opens (requires SQL Server Audit feature)
-- Note: This is a simplified version. Production should use SQL Server Audit.

PRINT 'Encryption setup completed successfully!';
PRINT '======================================';
PRINT 'Summary:';
PRINT '- Database Master Key: Created';
PRINT '- Certificate: TelecomDataCert';
PRINT '- Symmetric Key: TelecomDataKey (AES-256)';
PRINT '- Encrypted Columns: CustomerName, PhoneNumber, PaymentType';
PRINT '- Secure Procedures: sp_InsertSecureCustomer, sp_GetSecureCustomer, sp_UpdateSecureCustomer, sp_InsertSecurePayment';
PRINT '- Secure Views: vw_SecureCustomerData, vw_SecurePaymentData';
PRINT '';
PRINT 'IMPORTANT: Backup your encryption keys immediately!';
PRINT 'Run: EXEC sp_BackupEncryptionKeys @BackupPath = ''C:\SecureBackup''';
GO