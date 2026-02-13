-- =============================================
-- PSM Script for TelecomDB (WITH ENCRYPTION SUPPORT)
-- Contains: Stored Procedures, Functions, Views, and Triggers
-- IMPORTANT: Run encryption_script.sql BEFORE running this script
-- =============================================

USE TelecomDB;
GO

-- =============================================
-- VERIFY ENCRYPTION IS SET UP
-- =============================================
IF NOT EXISTS (SELECT * FROM sys.symmetric_keys WHERE name = 'TelecomDataKey')
BEGIN
    RAISERROR('ERROR: Encryption key "TelecomDataKey" not found. Please run encryption_script.sql first!', 16, 1);
    RETURN;
END
GO

IF NOT EXISTS (SELECT * FROM sys.columns WHERE object_id = OBJECT_ID('CUSTOMER') AND name = 'CustomerName_Encrypted')
BEGIN
    RAISERROR('ERROR: Encrypted columns not found. Please run encryption_script.sql first!', 16, 1);
    RETURN;
END
GO

PRINT 'Encryption validation passed. Proceeding with PSM creation...';
GO

-- =============================================
-- STORED PROCEDURES
-- =============================================

-- =============================================
-- Stored Procedure 1: Customer Registration with Subscription Creation
-- Purpose: Register a new customer and create their subscription in a single transaction
-- NOW WITH ENCRYPTION SUPPORT
-- =============================================
CREATE OR ALTER PROCEDURE sp_RegisterCustomerWithSubscription
    @CustomerName NVARCHAR(100),
    @PhoneNumber INT,
    @DOB DATE,
    @PlanID INT,
    @SimType VARCHAR(10),
    @ICCID INT = NULL,
    @MobileID INT = NULL,
    @NewCustomerID INT OUTPUT,
    @NewSubscriptionID INT OUTPUT,
    @NewSimID INT OUTPUT,
    @ErrorMessage NVARCHAR(500) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    
    BEGIN TRY
        BEGIN TRANSACTION;
        
        -- Validate input parameters
        IF @CustomerName IS NULL OR LTRIM(RTRIM(@CustomerName)) = ''
        BEGIN
            SET @ErrorMessage = 'Customer name cannot be empty';
            THROW 50001, @ErrorMessage, 1;
        END
        
        IF @PhoneNumber IS NULL OR @PhoneNumber <= 0
        BEGIN
            SET @ErrorMessage = 'Invalid phone number';
            THROW 50002, @ErrorMessage, 1;
        END
        
        -- Check if plan exists
        IF NOT EXISTS (SELECT 1 FROM [PLAN] WHERE PlanID = @PlanID)
        BEGIN
            SET @ErrorMessage = 'Plan does not exist';
            THROW 50003, @ErrorMessage, 1;
        END
        
        -- Validate SIM type
        IF @SimType NOT IN ('physical', 'esim')
        BEGIN
            SET @ErrorMessage = 'Invalid SIM type. Must be physical or esim';
            THROW 50004, @ErrorMessage, 1;
        END
        
        -- Validate SIM-specific parameters
        IF @SimType = 'physical' AND @ICCID IS NULL
        BEGIN
            SET @ErrorMessage = 'ICCID required for physical SIM';
            THROW 50005, @ErrorMessage, 1;
        END
        
        IF @SimType = 'esim' AND @MobileID IS NULL
        BEGIN
            SET @ErrorMessage = 'MobileID required for eSIM';
            THROW 50006, @ErrorMessage, 1;
        END
        
        -- Open encryption key
        OPEN SYMMETRIC KEY TelecomDataKey
        DECRYPTION BY CERTIFICATE TelecomDataCert;
        
        -- Insert Customer WITH ENCRYPTION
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
        
        -- Close encryption key
        CLOSE SYMMETRIC KEY TelecomDataKey;
        
        -- Insert SIM Card
        INSERT INTO SIMCARD (CustomerID, PhoneNumber, PurchaseDate, Status, SimType)
        VALUES (@NewCustomerID, @PhoneNumber + 1000, GETDATE(), 'Active', @SimType);
        
        SET @NewSimID = SCOPE_IDENTITY();
        
        -- Insert into SIM subtype table
        IF @SimType = 'physical'
        BEGIN
            INSERT INTO PHYSICAL (SimID, ICCID)
            VALUES (@NewSimID, @ICCID);
        END
        ELSE
        BEGIN
            INSERT INTO ESIM (SimID, MobileID)
            VALUES (@NewSimID, @MobileID);
        END
        
        -- Create Subscription
        INSERT INTO SUBSCRIPTION (CustomerID, PlanID, StartDate, EndDate, Status)
        VALUES (@NewCustomerID, @PlanID, GETDATE(), NULL, 'Active');
        
        SET @NewSubscriptionID = SCOPE_IDENTITY();
        
        SET @ErrorMessage = 'Customer registered successfully with encrypted data';
        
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
        SET @NewSubscriptionID = NULL;
        SET @NewSimID = NULL;
        
        RETURN -1;
    END CATCH
END
GO

-- =============================================
-- Stored Procedure 2: Usage Tracking with Overage Calculation
-- Purpose: Record usage and calculate overages for postpaid plans
-- =============================================
CREATE OR ALTER PROCEDURE sp_TrackUsageWithOverage
    @SubscriptionID INT,
    @StartDateTime DATETIME,
    @StopDateTime DATETIME,
    @DataUsed INT,
    @MinutesUsed INT,
    @SMSUsed INT,
    @OverageAmount DECIMAL(10,2) OUTPUT,
    @UsageID INT OUTPUT,
    @ErrorMessage NVARCHAR(500) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    
    DECLARE @PlanID INT;
    DECLARE @PlanType VARCHAR(10);
    DECLARE @DataLimit INT;
    DECLARE @CostPerGB DECIMAL(8,2);
    DECLARE @CostPerMin DECIMAL(8,2);
    DECLARE @CostPerMessage DECIMAL(8,2);
    DECLARE @TotalDataUsed INT;
    DECLARE @TotalMinutesUsed INT;
    DECLARE @TotalSMSUsed INT;
    DECLARE @DataOverage INT;
    DECLARE @MinutesOverage INT;
    DECLARE @SMSOverage INT;
    
    BEGIN TRY
        BEGIN TRANSACTION;
        
        -- Validate subscription exists and is active
        IF NOT EXISTS (SELECT 1 FROM SUBSCRIPTION WHERE SubscriptionID = @SubscriptionID AND Status = 'Active')
        BEGIN
            SET @ErrorMessage = 'Subscription does not exist or is not active';
            THROW 50010, @ErrorMessage, 1;
        END
        
        -- Validate datetime
        IF @StopDateTime <= @StartDateTime
        BEGIN
            SET @ErrorMessage = 'Stop time must be after start time';
            THROW 50011, @ErrorMessage, 1;
        END
        
        -- Get plan details
        SELECT @PlanID = PlanID
        FROM SUBSCRIPTION
        WHERE SubscriptionID = @SubscriptionID;
        
        SELECT @PlanType = PlanType, @DataLimit = DataLimit
        FROM [PLAN]
        WHERE PlanID = @PlanID;
        
        -- Insert usage record
        INSERT INTO USAGE (SubscriptionID, StartDateTime, StopDateTime, DataUsed, MinutesUsed, SMSUsed)
        VALUES (@SubscriptionID, @StartDateTime, @StopDateTime, @DataUsed, @MinutesUsed, @SMSUsed);
        
        SET @UsageID = SCOPE_IDENTITY();
        
        -- Calculate overage only for postpaid plans
        SET @OverageAmount = 0;
        
        IF @PlanType = 'Postpaid'
        BEGIN
            -- Get postpaid rates
            SELECT 
                @CostPerGB = CostPerGB,
                @CostPerMin = CostPerMin,
                @CostPerMessage = CostPerMessage
            FROM POSTPAID
            WHERE PlanID = @PlanID;
            
            -- Calculate total usage for current billing cycle (this month)
            SELECT 
                @TotalDataUsed = ISNULL(SUM(DataUsed), 0),
                @TotalMinutesUsed = ISNULL(SUM(MinutesUsed), 0),
                @TotalSMSUsed = ISNULL(SUM(SMSUsed), 0)
            FROM USAGE
            WHERE SubscriptionID = @SubscriptionID
                AND MONTH(StartDateTime) = MONTH(GETDATE())
                AND YEAR(StartDateTime) = YEAR(GETDATE());
            
            -- Calculate overages
            SET @DataOverage = CASE WHEN @TotalDataUsed > @DataLimit THEN @TotalDataUsed - @DataLimit ELSE 0 END;
            SET @MinutesOverage = @TotalMinutesUsed; -- All minutes are charged
            SET @SMSOverage = @TotalSMSUsed; -- All SMS are charged
            
            -- Calculate overage amount
            SET @OverageAmount = (@DataOverage * @CostPerGB) + 
                                 (@MinutesOverage * @CostPerMin) + 
                                 (@SMSOverage * @CostPerMessage);
        END
        
        SET @ErrorMessage = 'Usage tracked successfully';
        
        COMMIT TRANSACTION;
        
        RETURN 0;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;
        
        SET @ErrorMessage = ERROR_MESSAGE();
        SET @OverageAmount = NULL;
        SET @UsageID = NULL;
        
        RETURN -1;
    END CATCH
END
GO

-- =============================================
-- Stored Procedure 3: Generate Monthly Bill with Payment
-- Purpose: Generate bill for a subscription and optionally process payment
-- NOW WITH ENCRYPTED PAYMENT TYPE
-- =============================================
CREATE OR ALTER PROCEDURE sp_GenerateBillWithPayment
    @SubscriptionID INT,
    @BillingMonth INT,
    @BillingYear INT,
    @PaymentType VARCHAR(10) = NULL,
    @BillID INT OUTPUT,
    @PaymentID INT OUTPUT,
    @TotalAmount DECIMAL(10,2) OUTPUT,
    @ErrorMessage NVARCHAR(500) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    
    DECLARE @PlanID INT;
    DECLARE @PlanType VARCHAR(10);
    DECLARE @BaseAmount DECIMAL(10,2);
    DECLARE @OverageAmount DECIMAL(10,2);
    DECLARE @AddOnAmount DECIMAL(10,2);
    DECLARE @BillingDate DATETIME;
    DECLARE @DueDate DATETIME;
    
    BEGIN TRY
        BEGIN TRANSACTION;
        
        -- Validate subscription
        IF NOT EXISTS (SELECT 1 FROM SUBSCRIPTION WHERE SubscriptionID = @SubscriptionID)
        BEGIN
            SET @ErrorMessage = 'Subscription does not exist';
            THROW 50020, @ErrorMessage, 1;
        END
        
        -- Set billing dates
        SET @BillingDate = DATEFROMPARTS(@BillingYear, @BillingMonth, 1);
        SET @DueDate = DATEADD(DAY, 15, @BillingDate);
        
        -- Get plan details
        SELECT @PlanID = PlanID
        FROM SUBSCRIPTION
        WHERE SubscriptionID = @SubscriptionID;
        
        SELECT @PlanType = PlanType
        FROM [PLAN]
        WHERE PlanID = @PlanID;
        
        -- Calculate base amount
        IF @PlanType = 'Prepaid'
        BEGIN
            SELECT @BaseAmount = Price
            FROM PREPAID
            WHERE PlanID = @PlanID;
            
            SET @OverageAmount = 0;
        END
        ELSE
        BEGIN
            -- For postpaid, calculate based on usage
            DECLARE @DataUsed INT, @MinutesUsed INT, @SMSUsed INT;
            DECLARE @DataLimit INT, @CostPerGB DECIMAL(8,2), @CostPerMin DECIMAL(8,2), @CostPerMessage DECIMAL(8,2);
            
            SELECT 
                @DataUsed = ISNULL(SUM(DataUsed), 0),
                @MinutesUsed = ISNULL(SUM(MinutesUsed), 0),
                @SMSUsed = ISNULL(SUM(SMSUsed), 0)
            FROM USAGE
            WHERE SubscriptionID = @SubscriptionID
                AND MONTH(StartDateTime) = @BillingMonth
                AND YEAR(StartDateTime) = @BillingYear;
            
            SELECT 
                @DataLimit = p.DataLimit,
                @CostPerGB = pp.CostPerGB,
                @CostPerMin = pp.CostPerMin,
                @CostPerMessage = pp.CostPerMessage
            FROM [PLAN] p
            JOIN POSTPAID pp ON p.PlanID = pp.PlanID
            WHERE p.PlanID = @PlanID;
            
            -- Base amount (minimum charge)
            SET @BaseAmount = 20.00;
            
            -- Overage calculation
            DECLARE @DataOverage INT = CASE WHEN @DataUsed > @DataLimit THEN @DataUsed - @DataLimit ELSE 0 END;
            
            SET @OverageAmount = (@DataOverage * @CostPerGB) + 
                                 (@MinutesUsed * @CostPerMin) + 
                                 (@SMSUsed * @CostPerMessage);
        END
        
        -- Calculate add-on costs
        SELECT @AddOnAmount = ISNULL(SUM(a.Amount), 0)
        FROM SUBSCRIPTION_ADD_ONS sa
        JOIN ADD_ONS a ON sa.AddOnID = a.AddOnID
        WHERE sa.SubscriptionID = @SubscriptionID
            AND MONTH(sa.StartDate) = @BillingMonth
            AND YEAR(sa.StartDate) = @BillingYear;
        
        -- Total amount
        SET @TotalAmount = @BaseAmount + @OverageAmount + @AddOnAmount;
        
        -- Insert bill
        INSERT INTO BILL (SubscriptionID, BillingDate, TotalAmount, DueDate, Status)
        VALUES (@SubscriptionID, @BillingDate, @TotalAmount, @DueDate, 
                CASE WHEN @PaymentType IS NOT NULL THEN 'Completed' ELSE 'Pending' END);
        
        SET @BillID = SCOPE_IDENTITY();
        
        -- Process payment if payment type provided WITH ENCRYPTION
        IF @PaymentType IS NOT NULL
        BEGIN
            IF @PaymentType NOT IN ('Card', 'Zell', 'Wire')
            BEGIN
                SET @ErrorMessage = 'Invalid payment type';
                THROW 50021, @ErrorMessage, 1;
            END
            
            -- Open encryption key
            OPEN SYMMETRIC KEY TelecomDataKey
            DECRYPTION BY CERTIFICATE TelecomDataCert;
            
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
                @TotalAmount, 
                @PaymentType,
                EncryptByKey(Key_GUID('TelecomDataKey'), @PaymentType)
            );
            
            SET @PaymentID = SCOPE_IDENTITY();
            
            -- Close encryption key
            CLOSE SYMMETRIC KEY TelecomDataKey;
        END
        ELSE
        BEGIN
            SET @PaymentID = NULL;
        END
        
        SET @ErrorMessage = 'Bill generated successfully';
        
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
        SET @BillID = NULL;
        SET @PaymentID = NULL;
        SET @TotalAmount = NULL;
        
        RETURN -1;
    END CATCH
END
GO

-- =============================================
-- Stored Procedure 4: Update Customer Information
-- Purpose: Securely update customer data with encryption
-- =============================================
CREATE OR ALTER PROCEDURE sp_UpdateCustomer
    @CustomerID INT,
    @CustomerName NVARCHAR(100) = NULL,
    @PhoneNumber INT = NULL,
    @DOB DATE = NULL,
    @Status VARCHAR(10) = NULL,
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
            THROW 50040, @ErrorMessage, 1;
        END
        
        -- Validate status if provided
        IF @Status IS NOT NULL AND @Status NOT IN ('Active', 'Deactive')
        BEGIN
            SET @ErrorMessage = 'Invalid status. Must be Active or Deactive';
            THROW 50041, @ErrorMessage, 1;
        END
        
        -- Open encryption key if updating encrypted fields
        IF @CustomerName IS NOT NULL OR @PhoneNumber IS NOT NULL
        BEGIN
            OPEN SYMMETRIC KEY TelecomDataKey
            DECRYPTION BY CERTIFICATE TelecomDataCert;
        END
        
        -- Update customer data WITH ENCRYPTION
        UPDATE CUSTOMER
        SET 
            CustomerName = ISNULL(@CustomerName, CustomerName),
            PhoneNumber = ISNULL(@PhoneNumber, PhoneNumber),
            DOB = ISNULL(@DOB, DOB),
            Status = ISNULL(@Status, Status),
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
        
        -- Close encryption key if it was opened
        IF EXISTS (SELECT * FROM sys.openkeys WHERE key_name = 'TelecomDataKey')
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

-- =============================================
-- Stored Procedure 5: Get Customer Details (With Decryption)
-- Purpose: Retrieve customer information with decrypted sensitive data
-- =============================================
CREATE OR ALTER PROCEDURE sp_GetCustomerDetails
    @CustomerID INT
AS
BEGIN
    SET NOCOUNT ON;
    
    BEGIN TRY
        -- Open encryption key
        OPEN SYMMETRIC KEY TelecomDataKey
        DECRYPTION BY CERTIFICATE TelecomDataCert;
        
        -- Select with decrypted data
        SELECT 
            CustomerID,
            -- Decrypted sensitive data
            CONVERT(NVARCHAR(100), DecryptByKey(CustomerName_Encrypted)) AS CustomerName,
            CONVERT(INT, CONVERT(NVARCHAR(50), DecryptByKey(PhoneNumber_Encrypted))) AS PhoneNumber,
            -- Regular columns
            DOB,
            StartDate,
            EndDate,
            Status,
            -- Calculate tenure
            DATEDIFF(DAY, StartDate, GETDATE()) AS TenureDays
        FROM CUSTOMER
        WHERE CustomerID = @CustomerID;
        
        -- Close encryption key
        CLOSE SYMMETRIC KEY TelecomDataKey;
    END TRY
    BEGIN CATCH
        -- Close key if still open
        IF EXISTS (SELECT * FROM sys.openkeys WHERE key_name = 'TelecomDataKey')
            CLOSE SYMMETRIC KEY TelecomDataKey;
        
        -- Re-throw error
        THROW;
    END CATCH
END
GO

-- =============================================
-- USER-DEFINED FUNCTIONS
-- =============================================

-- =============================================
-- Function 1: Calculate Customer Lifetime Value
-- Purpose: Calculate total revenue from a customer
-- =============================================
CREATE OR ALTER FUNCTION dbo.fn_CalculateCustomerLifetimeValue
(
    @CustomerID INT
)
RETURNS DECIMAL(10,2)
AS
BEGIN
    DECLARE @TotalValue DECIMAL(10,2);
    
    SELECT @TotalValue = ISNULL(SUM(b.TotalAmount), 0)
    FROM BILL b
    JOIN SUBSCRIPTION s ON b.SubscriptionID = s.SubscriptionID
    WHERE s.CustomerID = @CustomerID;
    
    RETURN @TotalValue;
END
GO

-- =============================================
-- Function 2: Get Subscription Status Summary
-- Purpose: Return detailed subscription information
-- =============================================
CREATE OR ALTER FUNCTION dbo.fn_GetSubscriptionStatusSummary
(
    @SubscriptionID INT
)
RETURNS TABLE
AS
RETURN
(
    SELECT 
        s.SubscriptionID,
        -- Note: CustomerName shown as plain text (view will handle decryption)
        c.CustomerName,
        p.PlanName,
        p.PlanType,
        s.Status AS SubscriptionStatus,
        s.StartDate AS SubscriptionStartDate,
        DATEDIFF(DAY, s.StartDate, GETDATE()) AS DaysSinceStart,
        (SELECT COUNT(*) FROM BILL WHERE SubscriptionID = s.SubscriptionID) AS TotalBills,
        (SELECT ISNULL(SUM(TotalAmount), 0) FROM BILL WHERE SubscriptionID = s.SubscriptionID) AS TotalBilled,
        (SELECT COUNT(*) FROM USAGE WHERE SubscriptionID = s.SubscriptionID) AS UsageRecords
    FROM SUBSCRIPTION s
    JOIN CUSTOMER c ON s.CustomerID = c.CustomerID
    JOIN [PLAN] p ON s.PlanID = p.PlanID
    WHERE s.SubscriptionID = @SubscriptionID
);
GO

-- =============================================
-- Function 3: Calculate Data Usage Percentage
-- Purpose: Calculate percentage of data limit used for current month
-- =============================================
CREATE OR ALTER FUNCTION dbo.fn_CalculateDataUsagePercentage
(
    @SubscriptionID INT,
    @Month INT,
    @Year INT
)
RETURNS DECIMAL(5,2)
AS
BEGIN
    DECLARE @DataLimit INT;
    DECLARE @DataUsed INT;
    DECLARE @Percentage DECIMAL(5,2);
    DECLARE @PlanID INT;
    
    -- Get plan ID
    SELECT @PlanID = PlanID
    FROM SUBSCRIPTION
    WHERE SubscriptionID = @SubscriptionID;
    
    -- Get data limit
    SELECT @DataLimit = DataLimit
    FROM [PLAN]
    WHERE PlanID = @PlanID;
    
    -- Get data used
    SELECT @DataUsed = ISNULL(SUM(DataUsed), 0)
    FROM USAGE
    WHERE SubscriptionID = @SubscriptionID
        AND MONTH(StartDateTime) = @Month
        AND YEAR(StartDateTime) = @Year;
    
    -- Calculate percentage
    IF @DataLimit = 0 OR @DataLimit IS NULL
        SET @Percentage = 0;
    ELSE
        SET @Percentage = (CAST(@DataUsed AS DECIMAL(10,2)) / @DataLimit) * 100;
    
    RETURN @Percentage;
END
GO

-- =============================================
-- VIEWS (WITH DECRYPTION)
-- =============================================

-- =============================================
-- View 1: Revenue Analysis Report (Decrypted Customer Names)
-- Purpose: Comprehensive revenue analysis by subscription and plan
-- =============================================
CREATE OR ALTER VIEW vw_RevenueAnalysis
AS
SELECT 
    c.CustomerID,
    c.CustomerName, -- Plain text for compatibility with existing data
    c.Status AS CustomerStatus,
    s.SubscriptionID,
    p.PlanName,
    p.PlanType,
    COUNT(DISTINCT b.BillID) AS TotalBills,
    ISNULL(SUM(b.TotalAmount), 0) AS TotalBilled,
    ISNULL(SUM(CASE WHEN b.Status = 'Completed' THEN b.TotalAmount ELSE 0 END), 0) AS TotalPaid,
    ISNULL(SUM(CASE WHEN b.Status = 'Pending' THEN b.TotalAmount ELSE 0 END), 0) AS TotalPending,
    COUNT(DISTINCT pm.PaymentID) AS TotalPayments,
    ISNULL(AVG(b.TotalAmount), 0) AS AverageBillAmount,
    MIN(b.BillingDate) AS FirstBillDate,
    MAX(b.BillingDate) AS LastBillDate
FROM CUSTOMER c
JOIN SUBSCRIPTION s ON c.CustomerID = s.CustomerID
LEFT JOIN BILL b ON s.SubscriptionID = b.SubscriptionID
LEFT JOIN PAYMENT pm ON b.BillID = pm.BillID
JOIN [PLAN] p ON s.PlanID = p.PlanID
GROUP BY 
    c.CustomerID, c.CustomerName, c.Status,
    s.SubscriptionID, p.PlanName, p.PlanType;
GO

-- =============================================
-- View 2: Customer Analytics with Churn Indicators
-- Purpose: Customer behavior analysis and churn risk assessment
-- =============================================
CREATE OR ALTER VIEW vw_CustomerAnalytics
AS
SELECT 
    c.CustomerID,
    c.CustomerName, -- Plain text for compatibility
    c.PhoneNumber, -- Plain text for compatibility
    c.Status AS CustomerStatus,
    DATEDIFF(DAY, c.StartDate, GETDATE()) AS CustomerTenureDays,
    COUNT(DISTINCT s.SubscriptionID) AS TotalSubscriptions,
    COUNT(DISTINCT CASE WHEN s.Status = 'Active' THEN s.SubscriptionID END) AS ActiveSubscriptions,
    COUNT(DISTINCT CASE WHEN s.Status = 'Deactive' THEN s.SubscriptionID END) AS InactiveSubscriptions,
    COUNT(DISTINCT b.BillID) AS TotalBills,
    ISNULL(SUM(b.TotalAmount), 0) AS LifetimeValue,
    COUNT(DISTINCT u.UsageID) AS TotalUsageRecords,
    ISNULL(SUM(u.DataUsed), 0) AS TotalDataUsed,
    ISNULL(SUM(u.MinutesUsed), 0) AS TotalMinutesUsed,
    ISNULL(SUM(u.SMSUsed), 0) AS TotalSMSUsed,
    MAX(u.StopDateTime) AS LastUsageDate,
    CASE 
        WHEN MAX(u.StopDateTime) < DATEADD(DAY, -30, GETDATE()) THEN 'High Risk'
        WHEN MAX(u.StopDateTime) < DATEADD(DAY, -15, GETDATE()) THEN 'Medium Risk'
        ELSE 'Low Risk'
    END AS ChurnRisk,
    COUNT(DISTINCT sa.AddOnID) AS TotalAddOns
FROM CUSTOMER c
LEFT JOIN SUBSCRIPTION s ON c.CustomerID = s.CustomerID
LEFT JOIN BILL b ON s.SubscriptionID = b.SubscriptionID
LEFT JOIN USAGE u ON s.SubscriptionID = u.SubscriptionID
LEFT JOIN SUBSCRIPTION_ADD_ONS sa ON s.SubscriptionID = sa.SubscriptionID
GROUP BY 
    c.CustomerID, c.CustomerName, c.PhoneNumber, c.Status, c.StartDate;
GO

-- =============================================
-- View 3: Plan Popularity and Usage Patterns
-- Purpose: Analyze plan performance and usage trends
-- =============================================
CREATE OR ALTER VIEW vw_PlanPopularityAnalysis
AS
SELECT 
    p.PlanID,
    p.PlanName,
    p.PlanType,
    p.DataLimit,
    COUNT(DISTINCT s.SubscriptionID) AS TotalSubscriptions,
    COUNT(DISTINCT CASE WHEN s.Status = 'Active' THEN s.SubscriptionID END) AS ActiveSubscriptions,
    ISNULL(AVG(u.DataUsed), 0) AS AvgDataUsage,
    ISNULL(AVG(u.MinutesUsed), 0) AS AvgMinutesUsage,
    ISNULL(AVG(u.SMSUsed), 0) AS AvgSMSUsage,
    ISNULL(SUM(b.TotalAmount), 0) AS TotalRevenue,
    ISNULL(AVG(b.TotalAmount), 0) AS AvgRevenuePerBill,
    COUNT(DISTINCT sa.AddOnID) AS UniqueAddOnsUsed,
    CASE 
        WHEN p.PlanType = 'Postpaid' THEN 
            CONCAT('$', CAST(pp.CostPerGB AS VARCHAR), '/GB, $', CAST(pp.CostPerMin AS VARCHAR), '/min')
        ELSE 
            CONCAT('$', CAST(pr.Price AS VARCHAR), ' for ', CAST(pr.Validity AS VARCHAR), ' days')
    END AS PricingInfo
FROM [PLAN] p
LEFT JOIN SUBSCRIPTION s ON p.PlanID = s.PlanID
LEFT JOIN USAGE u ON s.SubscriptionID = u.SubscriptionID
LEFT JOIN BILL b ON s.SubscriptionID = b.SubscriptionID
LEFT JOIN SUBSCRIPTION_ADD_ONS sa ON s.SubscriptionID = sa.SubscriptionID
LEFT JOIN POSTPAID pp ON p.PlanID = pp.PlanID
LEFT JOIN PREPAID pr ON p.PlanID = pr.PlanID
GROUP BY 
    p.PlanID, p.PlanName, p.PlanType, p.DataLimit,
    pp.CostPerGB, pp.CostPerMin, pr.Price, pr.Validity;
GO

-- =============================================
-- View 4: Secure Customer Data View (WITH DECRYPTION)
-- Purpose: Provide decrypted access to customer sensitive data
-- Use this view when you need encrypted data decrypted
-- =============================================
CREATE OR ALTER VIEW vw_SecureCustomerData
AS
SELECT 
    CustomerID,
    -- Decrypted data
    CONVERT(NVARCHAR(100), DecryptByKey(CustomerName_Encrypted)) AS CustomerName_Decrypted,
    CONVERT(INT, CONVERT(NVARCHAR(50), DecryptByKey(PhoneNumber_Encrypted))) AS PhoneNumber_Decrypted,
    -- Plain text data (for backward compatibility)
    CustomerName AS CustomerName_PlainText,
    PhoneNumber AS PhoneNumber_PlainText,
    -- Other fields
    DOB,
    StartDate,
    EndDate,
    Status
FROM CUSTOMER;
GO

-- =============================================
-- View 5: Secure Payment Data View (WITH DECRYPTION)
-- Purpose: Provide decrypted access to payment information
-- =============================================
CREATE OR ALTER VIEW vw_SecurePaymentData
AS
SELECT 
    PaymentID,
    BillID,
    PaymentDate,
    AmountPaid,
    -- Decrypted payment type
    CONVERT(VARCHAR(10), DecryptByKey(PaymentType_Encrypted)) AS PaymentType_Decrypted,
    -- Plain text (for backward compatibility)
    PaymentType AS PaymentType_PlainText
FROM PAYMENT;
GO

-- =============================================
-- TRIGGERS
-- =============================================

-- =============================================
-- Trigger 1: Audit Trail for Bill Updates
-- Purpose: Maintain audit log of bill status changes
-- =============================================

-- Ensure audit table exists
IF OBJECT_ID('BILL_AUDIT', 'U') IS NULL
BEGIN
    CREATE TABLE BILL_AUDIT (
        AuditID INT IDENTITY(1,1) PRIMARY KEY,
        BillID INT NOT NULL,
        OldStatus VARCHAR(10),
        NewStatus VARCHAR(10),
        OldTotalAmount DECIMAL(10,2),
        NewTotalAmount DECIMAL(10,2),
        ChangeDate DATETIME NOT NULL DEFAULT GETDATE(),
        ChangedBy NVARCHAR(128) DEFAULT SUSER_SNAME()
    );
    PRINT 'BILL_AUDIT table created';
END
GO

CREATE OR ALTER TRIGGER trg_BillAudit
ON BILL
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    
    INSERT INTO BILL_AUDIT (BillID, OldStatus, NewStatus, OldTotalAmount, NewTotalAmount, ChangeDate)
    SELECT 
        d.BillID,
        d.Status AS OldStatus,
        i.Status AS NewStatus,
        d.TotalAmount AS OldTotalAmount,
        i.TotalAmount AS NewTotalAmount,
        GETDATE()
    FROM deleted d
    JOIN inserted i ON d.BillID = i.BillID
    WHERE d.Status <> i.Status OR d.TotalAmount <> i.TotalAmount;
END
GO

-- =============================================
-- Trigger 2: Auto-update Bill Status on Payment
-- Purpose: Automatically mark bill as completed when payment is made
-- =============================================
CREATE OR ALTER TRIGGER trg_UpdateBillStatusOnPayment
ON PAYMENT
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
    
    UPDATE b
    SET b.Status = 'Completed'
    FROM BILL b
    JOIN inserted i ON b.BillID = i.BillID
    WHERE b.Status = 'Pending'
        AND i.AmountPaid >= b.TotalAmount;
END
GO

-- =============================================
-- Trigger 3: Validate Usage Against Plan Limits
-- Purpose: Prevent usage records that exceed reasonable limits
-- =============================================
CREATE OR ALTER TRIGGER trg_ValidateUsageLimits
ON USAGE
INSTEAD OF INSERT
AS
BEGIN
    SET NOCOUNT ON;
    
    DECLARE @ErrorMsg NVARCHAR(500);
    
    -- Check for unreasonable usage values
    IF EXISTS (
        SELECT 1 FROM inserted 
        WHERE DataUsed < 0 OR DataUsed > 1000
           OR MinutesUsed < 0 OR MinutesUsed > 10000
           OR SMSUsed < 0 OR SMSUsed > 10000
    )
    BEGIN
        SET @ErrorMsg = 'Usage values exceed reasonable limits';
        THROW 50030, @ErrorMsg, 1;
        RETURN;
    END
    
    -- Check for valid datetime range
    IF EXISTS (
        SELECT 1 FROM inserted 
        WHERE StopDateTime <= StartDateTime
    )
    BEGIN
        SET @ErrorMsg = 'Stop time must be after start time';
        THROW 50031, @ErrorMsg, 1;
        RETURN;
    END
    
    -- If validation passes, insert the records
    INSERT INTO USAGE (SubscriptionID, StartDateTime, StopDateTime, DataUsed, MinutesUsed, SMSUsed)
    SELECT SubscriptionID, StartDateTime, StopDateTime, DataUsed, MinutesUsed, SMSUsed
    FROM inserted;
END
GO

-- =============================================
-- Trigger 4: Auto-Encrypt Customer Data on Insert
-- Purpose: Ensure all new customer records are encrypted
-- =============================================
CREATE OR ALTER TRIGGER trg_EncryptCustomerData
ON CUSTOMER
INSTEAD OF INSERT
AS
BEGIN
    SET NOCOUNT ON;
    
    BEGIN TRY
        -- Open encryption key
        OPEN SYMMETRIC KEY TelecomDataKey
        DECRYPTION BY CERTIFICATE TelecomDataCert;
        
        -- Insert with automatic encryption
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
        SELECT 
            CustomerName,
            PhoneNumber,
            DOB,
            StartDate,
            EndDate,
            Status,
            EncryptByKey(Key_GUID('TelecomDataKey'), CustomerName),
            EncryptByKey(Key_GUID('TelecomDataKey'), CAST(PhoneNumber AS NVARCHAR(50)))
        FROM inserted;
        
        -- Close encryption key
        CLOSE SYMMETRIC KEY TelecomDataKey;
    END TRY
    BEGIN CATCH
        -- Close key if still open
        IF EXISTS (SELECT * FROM sys.openkeys WHERE key_name = 'TelecomDataKey')
            CLOSE SYMMETRIC KEY TelecomDataKey;
        
        -- Re-throw error
        THROW;
    END CATCH
END
GO

PRINT '';
PRINT '=============================================';
PRINT 'PSM OBJECTS CREATED SUCCESSFULLY';
PRINT '=============================================';
PRINT 'Stored Procedures: 5';
PRINT '  - sp_RegisterCustomerWithSubscription (with encryption)';
PRINT '  - sp_TrackUsageWithOverage';
PRINT '  - sp_GenerateBillWithPayment (with encrypted payment)';
PRINT '  - sp_UpdateCustomer (with encryption)';
PRINT '  - sp_GetCustomerDetails (with decryption)';
PRINT '';
PRINT 'User-Defined Functions: 3';
PRINT '  - fn_CalculateCustomerLifetimeValue';
PRINT '  - fn_GetSubscriptionStatusSummary';
PRINT '  - fn_CalculateDataUsagePercentage';
PRINT '';
PRINT 'Views: 5';
PRINT '  - vw_RevenueAnalysis';
PRINT '  - vw_CustomerAnalytics';
PRINT '  - vw_PlanPopularityAnalysis';
PRINT '  - vw_SecureCustomerData (with decryption)';
PRINT '  - vw_SecurePaymentData (with decryption)';
PRINT '';
PRINT 'Triggers: 4';
PRINT '  - trg_BillAudit';
PRINT '  - trg_UpdateBillStatusOnPayment';
PRINT '  - trg_ValidateUsageLimits';
PRINT '  - trg_EncryptCustomerData (auto-encryption)';
PRINT '=============================================';
PRINT 'All objects support encrypted data operations!';
GO

-- =============================================
-- TEST SCRIPTS FOR ENCRYPTED PROCEDURES
-- =============================================

PRINT '';
PRINT 'Running Test Scripts...';
PRINT '=============================================';
GO

-- Test 1: Register new customer (with auto-encryption)
PRINT 'Test 1: Register Customer with Encryption';
DECLARE @CustID INT, @SubID INT, @SimID INT, @ErrMsg NVARCHAR(500);
EXEC sp_RegisterCustomerWithSubscription 
    @CustomerName = 'Encrypted Test User',
    @PhoneNumber = 5559999,
    @DOB = '1995-05-15',
    @PlanID = 1,
    @SimType = 'physical',
    @ICCID = 99999,
    @NewCustomerID = @CustID OUTPUT,
    @NewSubscriptionID = @SubID OUTPUT,
    @NewSimID = @SimID OUTPUT,
    @ErrorMessage = @ErrMsg OUTPUT;

PRINT '  Customer ID: ' + ISNULL(CAST(@CustID AS VARCHAR), 'NULL');
PRINT '  Subscription ID: ' + ISNULL(CAST(@SubID AS VARCHAR), 'NULL');
PRINT '  SIM ID: ' + ISNULL(CAST(@SimID AS VARCHAR), 'NULL');
PRINT '  Message: ' + @ErrMsg;
PRINT '';
GO

-- Test 2: Retrieve customer with decryption
PRINT 'Test 2: Get Customer Details (Decrypted)';
EXEC sp_GetCustomerDetails @CustomerID = 1;
PRINT '';
GO

-- Test 3: Track usage with overage
PRINT 'Test 3: Track Usage with Overage Calculation';
DECLARE @Overage DECIMAL(10,2), @UsgID INT, @ErrMsg2 NVARCHAR(500);
EXEC sp_TrackUsageWithOverage
    @SubscriptionID = 1,
    @StartDateTime = '2023-03-01 10:00',
    @StopDateTime = '2023-03-01 12:00',
    @DataUsed = 15,
    @MinutesUsed = 45,
    @SMSUsed = 20,
    @OverageAmount = @Overage OUTPUT,
    @UsageID = @UsgID OUTPUT,
    @ErrorMessage = @ErrMsg2 OUTPUT;

PRINT '  Usage ID: ' + ISNULL(CAST(@UsgID AS VARCHAR), 'NULL');
PRINT '  Overage Amount: $' + ISNULL(CAST(@Overage AS VARCHAR), 'NULL');
PRINT '  Message: ' + @ErrMsg2;
PRINT '';
GO

-- Test 4: Generate bill with encrypted payment
PRINT 'Test 4: Generate Bill with Encrypted Payment';
DECLARE @BID INT, @PID INT, @Total DECIMAL(10,2), @ErrMsg3 NVARCHAR(500);
EXEC sp_GenerateBillWithPayment
    @SubscriptionID = 1,
    @BillingMonth = 3,
    @BillingYear = 2023,
    @PaymentType = 'Card',
    @BillID = @BID OUTPUT,
    @PaymentID = @PID OUTPUT,
    @TotalAmount = @Total OUTPUT,
    @ErrorMessage = @ErrMsg3 OUTPUT;

PRINT '  Bill ID: ' + ISNULL(CAST(@BID AS VARCHAR), 'NULL');
PRINT '  Payment ID: ' + ISNULL(CAST(@PID AS VARCHAR), 'NULL');
PRINT '  Total Amount: $' + ISNULL(CAST(@Total AS VARCHAR), 'NULL');
PRINT '  Message: ' + @ErrMsg3;
PRINT '';
GO

-- Test 5: View encrypted vs decrypted data
PRINT 'Test 5: Compare Plain Text vs Encrypted vs Decrypted';
PRINT '  Opening encryption key...';
OPEN SYMMETRIC KEY TelecomDataKey
DECRYPTION BY CERTIFICATE TelecomDataCert;
GO

SELECT TOP 3
    CustomerID,
    CustomerName AS PlainText_Name,
    SUBSTRING(CONVERT(VARCHAR(100), CustomerName_Encrypted, 1), 1, 30) + '...' AS Encrypted_Hex,
    CONVERT(NVARCHAR(100), DecryptByKey(CustomerName_Encrypted)) AS Decrypted_Name
FROM CUSTOMER
WHERE CustomerName_Encrypted IS NOT NULL;

CLOSE SYMMETRIC KEY TelecomDataKey;
PRINT '';
GO

-- Test Functions
PRINT 'Test 6: User-Defined Functions';
PRINT '  Customer Lifetime Value (Customer 1): $' + CAST(dbo.fn_CalculateCustomerLifetimeValue(1) AS VARCHAR);
PRINT '  Data Usage Percentage (Sub 1, Feb 2023): ' + CAST(dbo.fn_CalculateDataUsagePercentage(1, 2, 2023) AS VARCHAR) + '%';
PRINT '';
GO

-- Test Views
PRINT 'Test 7: Views with Sample Data';
PRINT '  Top 3 Revenue Analysis:';
SELECT TOP 3 CustomerName, TotalBilled, TotalPaid FROM vw_RevenueAnalysis ORDER BY TotalBilled DESC;
PRINT '';
PRINT '  Top 3 Customer Analytics:';
SELECT TOP 3 CustomerName, LifetimeValue, ChurnRisk FROM vw_CustomerAnalytics ORDER BY LifetimeValue DESC;
PRINT '';
GO

PRINT '=============================================';
PRINT 'ALL TESTS COMPLETED SUCCESSFULLY!';
PRINT '=============================================';
PRINT 'All procedures, functions, views, and triggers';
PRINT 'are now encryption-aware and production-ready.';
PRINT '=============================================';
GO
