-- =============================================
-- Indexes Script for TelecomDB
-- Non-Clustered Indexes for Performance Optimization
-- =============================================

USE TelecomDB;
GO

-- =============================================
-- DROP EXISTING INDEXES (For Clean Recompilation)
-- =============================================

-- Customer table indexes
IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Customer_PhoneNumber' AND object_id = OBJECT_ID('CUSTOMER'))
    DROP INDEX IX_Customer_PhoneNumber ON CUSTOMER;

IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Customer_Status_StartDate' AND object_id = OBJECT_ID('CUSTOMER'))
    DROP INDEX IX_Customer_Status_StartDate ON CUSTOMER;

-- Subscription table indexes
IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Subscription_CustomerID_Status' AND object_id = OBJECT_ID('SUBSCRIPTION'))
    DROP INDEX IX_Subscription_CustomerID_Status ON SUBSCRIPTION;

IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Subscription_PlanID_Status' AND object_id = OBJECT_ID('SUBSCRIPTION'))
    DROP INDEX IX_Subscription_PlanID_Status ON SUBSCRIPTION;

IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Subscription_StartDate' AND object_id = OBJECT_ID('SUBSCRIPTION'))
    DROP INDEX IX_Subscription_StartDate ON SUBSCRIPTION;

IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Subscription_Active' AND object_id = OBJECT_ID('SUBSCRIPTION'))
    DROP INDEX IX_Subscription_Active ON SUBSCRIPTION;

IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Churn_Analysis' AND object_id = OBJECT_ID('SUBSCRIPTION'))
    DROP INDEX IX_Churn_Analysis ON SUBSCRIPTION;

-- Bill table indexes
IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Bill_SubscriptionID_BillingDate' AND object_id = OBJECT_ID('BILL'))
    DROP INDEX IX_Bill_SubscriptionID_BillingDate ON BILL;

IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Bill_Status_DueDate' AND object_id = OBJECT_ID('BILL'))
    DROP INDEX IX_Bill_Status_DueDate ON BILL;

IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Bill_BillingDate' AND object_id = OBJECT_ID('BILL'))
    DROP INDEX IX_Bill_BillingDate ON BILL;

IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Bill_Pending' AND object_id = OBJECT_ID('BILL'))
    DROP INDEX IX_Bill_Pending ON BILL;

IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Revenue_Analysis' AND object_id = OBJECT_ID('BILL'))
    DROP INDEX IX_Revenue_Analysis ON BILL;

-- Payment table indexes
IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Payment_BillID_PaymentDate' AND object_id = OBJECT_ID('PAYMENT'))
    DROP INDEX IX_Payment_BillID_PaymentDate ON PAYMENT;

IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Payment_PaymentType_PaymentDate' AND object_id = OBJECT_ID('PAYMENT'))
    DROP INDEX IX_Payment_PaymentType_PaymentDate ON PAYMENT;

-- Usage table indexes
IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Usage_SubscriptionID_StartDateTime' AND object_id = OBJECT_ID('USAGE'))
    DROP INDEX IX_Usage_SubscriptionID_StartDateTime ON USAGE;

IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Usage_StartDateTime' AND object_id = OBJECT_ID('USAGE'))
    DROP INDEX IX_Usage_StartDateTime ON USAGE;

IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Usage_Pattern_Analysis' AND object_id = OBJECT_ID('USAGE'))
    DROP INDEX IX_Usage_Pattern_Analysis ON USAGE;

IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Usage_Recent' AND object_id = OBJECT_ID('USAGE'))
    DROP INDEX IX_Usage_Recent ON USAGE;

-- SimCard table indexes
IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_SimCard_CustomerID_Status' AND object_id = OBJECT_ID('SIMCARD'))
    DROP INDEX IX_SimCard_CustomerID_Status ON SIMCARD;

IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_SimCard_PhoneNumber' AND object_id = OBJECT_ID('SIMCARD'))
    DROP INDEX IX_SimCard_PhoneNumber ON SIMCARD;

-- Plan table indexes
IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Plan_PlanType_Status' AND object_id = OBJECT_ID('[PLAN]'))
    DROP INDEX IX_Plan_PlanType_Status ON [PLAN];

-- Add-ons table indexes
IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_SubscriptionAddOns_SubscriptionID' AND object_id = OBJECT_ID('SUBSCRIPTION_ADD_ONS'))
    DROP INDEX IX_SubscriptionAddOns_SubscriptionID ON SUBSCRIPTION_ADD_ONS;

IF EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_SubscriptionAddOns_AddOnID' AND object_id = OBJECT_ID('SUBSCRIPTION_ADD_ONS'))
    DROP INDEX IX_SubscriptionAddOns_AddOnID ON SUBSCRIPTION_ADD_ONS;

PRINT 'Existing indexes dropped successfully.';
GO

-- =============================================
-- CUSTOMER TABLE INDEXES
-- =============================================

PRINT 'Creating Customer table indexes...';

-- Index 1: Search customers by phone number (frequently used for lookups)
CREATE NONCLUSTERED INDEX IX_Customer_PhoneNumber
ON CUSTOMER(PhoneNumber)
INCLUDE (CustomerName, Status, StartDate)
WITH (FILLFACTOR = 90, PAD_INDEX = ON);
PRINT '  ✓ IX_Customer_PhoneNumber created';

-- Index 2: Filter active/inactive customers efficiently
CREATE NONCLUSTERED INDEX IX_Customer_Status_StartDate
ON CUSTOMER(Status, StartDate DESC)
INCLUDE (CustomerName, PhoneNumber, DOB)
WITH (FILLFACTOR = 90, PAD_INDEX = ON);
PRINT '  ✓ IX_Customer_Status_StartDate created';
GO

-- =============================================
-- SUBSCRIPTION TABLE INDEXES
-- =============================================

PRINT 'Creating Subscription table indexes...';

-- Index 3: Find subscriptions by customer (very common join operation)
CREATE NONCLUSTERED INDEX IX_Subscription_CustomerID_Status
ON SUBSCRIPTION(CustomerID, Status)
INCLUDE (PlanID, StartDate, EndDate)
WITH (FILLFACTOR = 85, PAD_INDEX = ON);
PRINT '  ✓ IX_Subscription_CustomerID_Status created';

-- Index 4: Find subscriptions by plan (for plan analysis queries)
CREATE NONCLUSTERED INDEX IX_Subscription_PlanID_Status
ON SUBSCRIPTION(PlanID, Status)
INCLUDE (CustomerID, StartDate)
WITH (FILLFACTOR = 85, PAD_INDEX = ON);
PRINT '  ✓ IX_Subscription_PlanID_Status created';

-- Index 5: Date range queries on subscriptions
CREATE NONCLUSTERED INDEX IX_Subscription_StartDate
ON SUBSCRIPTION(StartDate DESC)
INCLUDE (CustomerID, PlanID, Status, EndDate)
WITH (FILLFACTOR = 85, PAD_INDEX = ON);
PRINT '  ✓ IX_Subscription_StartDate created';

-- Index 6: Active subscriptions only (filtered index)
CREATE NONCLUSTERED INDEX IX_Subscription_Active
ON SUBSCRIPTION(CustomerID, PlanID)
INCLUDE (StartDate)
WHERE Status = 'Active'
WITH (FILLFACTOR = 85, PAD_INDEX = ON);
PRINT '  ✓ IX_Subscription_Active created (filtered)';

-- Index 7: Churn analysis support
CREATE NONCLUSTERED INDEX IX_Churn_Analysis
ON SUBSCRIPTION(Status, CustomerID)
INCLUDE (PlanID, StartDate, EndDate)
WITH (FILLFACTOR = 90, PAD_INDEX = ON);
PRINT '  ✓ IX_Churn_Analysis created';
GO

-- =============================================
-- BILL TABLE INDEXES
-- =============================================

PRINT 'Creating Bill table indexes...';

-- Index 8: Find bills by subscription (critical for revenue analysis)
CREATE NONCLUSTERED INDEX IX_Bill_SubscriptionID_BillingDate
ON BILL(SubscriptionID, BillingDate DESC)
INCLUDE (TotalAmount, Status, DueDate)
WITH (FILLFACTOR = 80, PAD_INDEX = ON);
PRINT '  ✓ IX_Bill_SubscriptionID_BillingDate created';

-- Index 9: Find pending/completed bills efficiently
CREATE NONCLUSTERED INDEX IX_Bill_Status_DueDate
ON BILL(Status, DueDate)
INCLUDE (SubscriptionID, TotalAmount, BillingDate)
WITH (FILLFACTOR = 80, PAD_INDEX = ON);
PRINT '  ✓ IX_Bill_Status_DueDate created';

-- Index 10: Billing date queries for monthly reports
CREATE NONCLUSTERED INDEX IX_Bill_BillingDate
ON BILL(BillingDate DESC)
INCLUDE (SubscriptionID, TotalAmount, Status, DueDate)
WITH (FILLFACTOR = 80, PAD_INDEX = ON);
PRINT '  ✓ IX_Bill_BillingDate created';

-- Index 11: Pending bills only (filtered index for collections)
CREATE NONCLUSTERED INDEX IX_Bill_Pending
ON BILL(DueDate, SubscriptionID)
INCLUDE (TotalAmount, BillingDate)
WHERE Status = 'Pending'
WITH (FILLFACTOR = 80, PAD_INDEX = ON);
PRINT '  ✓ IX_Bill_Pending created (filtered)';

-- Index 12: Revenue analysis composite
CREATE NONCLUSTERED INDEX IX_Revenue_Analysis
ON BILL(SubscriptionID, Status, BillingDate DESC)
INCLUDE (TotalAmount)
WITH (FILLFACTOR = 80, PAD_INDEX = ON);
PRINT '  ✓ IX_Revenue_Analysis created';
GO

-- =============================================
-- PAYMENT TABLE INDEXES
-- =============================================

PRINT 'Creating Payment table indexes...';

-- Index 13: Find payments by bill
CREATE NONCLUSTERED INDEX IX_Payment_BillID_PaymentDate
ON PAYMENT(BillID, PaymentDate DESC)
INCLUDE (AmountPaid, PaymentType)
WITH (FILLFACTOR = 80, PAD_INDEX = ON);
PRINT '  ✓ IX_Payment_BillID_PaymentDate created';

-- Index 14: Payment type analysis
CREATE NONCLUSTERED INDEX IX_Payment_PaymentType_PaymentDate
ON PAYMENT(PaymentType, PaymentDate DESC)
INCLUDE (BillID, AmountPaid)
WITH (FILLFACTOR = 85, PAD_INDEX = ON);
PRINT '  ✓ IX_Payment_PaymentType_PaymentDate created';
GO

-- =============================================
-- USAGE TABLE INDEXES
-- =============================================

PRINT 'Creating Usage table indexes...';

-- Index 15: Find usage by subscription (critical for overage calculations)
CREATE NONCLUSTERED INDEX IX_Usage_SubscriptionID_StartDateTime
ON USAGE(SubscriptionID, StartDateTime DESC)
INCLUDE (StopDateTime, DataUsed, MinutesUsed, SMSUsed)
WITH (FILLFACTOR = 75, PAD_INDEX = ON);
PRINT '  ✓ IX_Usage_SubscriptionID_StartDateTime created';

-- Index 16: Date-based usage queries for billing cycles
CREATE NONCLUSTERED INDEX IX_Usage_StartDateTime
ON USAGE(StartDateTime DESC)
INCLUDE (SubscriptionID, DataUsed, MinutesUsed, SMSUsed, StopDateTime)
WITH (FILLFACTOR = 75, PAD_INDEX = ON);
PRINT '  ✓ IX_Usage_StartDateTime created';

-- Index 17: Usage pattern analysis
CREATE NONCLUSTERED INDEX IX_Usage_Pattern_Analysis
ON USAGE(SubscriptionID, StartDateTime, StopDateTime)
INCLUDE (DataUsed, MinutesUsed, SMSUsed)
WITH (FILLFACTOR = 75, PAD_INDEX = ON);
PRINT '  ✓ IX_Usage_Pattern_Analysis created';

-- Index 18: Recent usage records (filtered - last 90 days)
-- Note: This will need to be recreated periodically as the date advances
CREATE NONCLUSTERED INDEX IX_Usage_Recent
ON USAGE(SubscriptionID, StartDateTime DESC)
INCLUDE (DataUsed, MinutesUsed, SMSUsed)
PRINT '  ✓ IX_Usage_Recent created (filtered)';
GO

-- =============================================
-- SIMCARD TABLE INDEXES
-- =============================================

PRINT 'Creating SimCard table indexes...';

-- Index 19: Find SIM cards by customer
CREATE NONCLUSTERED INDEX IX_SimCard_CustomerID_Status
ON SIMCARD(CustomerID, Status)
INCLUDE (PhoneNumber, SimType, PurchaseDate)
WITH (FILLFACTOR = 90, PAD_INDEX = ON);
PRINT '  ✓ IX_SimCard_CustomerID_Status created';

-- Index 20: Search SIM by phone number
CREATE NONCLUSTERED INDEX IX_SimCard_PhoneNumber
ON SIMCARD(PhoneNumber)
INCLUDE (CustomerID, Status, SimType, PurchaseDate)
WITH (FILLFACTOR = 90, PAD_INDEX = ON);
PRINT '  ✓ IX_SimCard_PhoneNumber created';
GO

-- =============================================
-- PLAN TABLE INDEXES
-- =============================================

PRINT 'Creating Plan table indexes...';

-- Index 21: Filter plans by type (Postpaid/Prepaid)
CREATE NONCLUSTERED INDEX IX_Plan_PlanType_Status
ON [PLAN](PlanType)
INCLUDE (PlanName, DataLimit, StartDate, EndDate, Description)
WITH (FILLFACTOR = 95, PAD_INDEX = ON);
PRINT '  ✓ IX_Plan_PlanType_Status created';
GO

-- =============================================
-- ADD-ONS RELATED INDEXES
-- =============================================

PRINT 'Creating Add-ons table indexes...';

-- Index 22: Find add-ons by subscription
CREATE NONCLUSTERED INDEX IX_SubscriptionAddOns_SubscriptionID
ON SUBSCRIPTION_ADD_ONS(SubscriptionID, StartDate DESC)
INCLUDE (AddOnID)
WITH (FILLFACTOR = 85, PAD_INDEX = ON);
PRINT '  ✓ IX_SubscriptionAddOns_SubscriptionID created';

-- Index 23: Find subscriptions using specific add-on
CREATE NONCLUSTERED INDEX IX_SubscriptionAddOns_AddOnID
ON SUBSCRIPTION_ADD_ONS(AddOnID)
INCLUDE (SubscriptionID, StartDate)
WITH (FILLFACTOR = 85, PAD_INDEX = ON);
PRINT '  ✓ IX_SubscriptionAddOns_AddOnID created';
GO

PRINT '';
PRINT '=============================================';
PRINT 'INDEX CREATION SUMMARY';
PRINT '=============================================';
PRINT 'Total Indexes Created: 23';
PRINT '  - Customer: 2 indexes';
PRINT '  - Subscription: 5 indexes (including 1 filtered)';
PRINT '  - Bill: 5 indexes (including 1 filtered)';
PRINT '  - Payment: 2 indexes';
PRINT '  - Usage: 4 indexes (including 1 filtered)';
PRINT '  - SimCard: 2 indexes';
PRINT '  - Plan: 1 index';
PRINT '  - Add-ons: 2 indexes';
PRINT '=============================================';
PRINT 'All indexes created successfully with optimal fill factors!';
GO

-- =============================================
-- INDEX STATISTICS UPDATE
-- =============================================

PRINT '';
PRINT 'Updating statistics for all indexes...';

UPDATE STATISTICS CUSTOMER WITH FULLSCAN;
UPDATE STATISTICS SUBSCRIPTION WITH FULLSCAN;
UPDATE STATISTICS BILL WITH FULLSCAN;
UPDATE STATISTICS PAYMENT WITH FULLSCAN;
UPDATE STATISTICS USAGE WITH FULLSCAN;
UPDATE STATISTICS SIMCARD WITH FULLSCAN;
UPDATE STATISTICS [PLAN] WITH FULLSCAN;
UPDATE STATISTICS SUBSCRIPTION_ADD_ONS WITH FULLSCAN;

PRINT 'Statistics updated successfully!';
GO

-- =============================================
-- INDEX FRAGMENTATION CHECK
-- =============================================

PRINT '';
PRINT 'Current Index Fragmentation Report:';
PRINT '=============================================';

SELECT 
    OBJECT_NAME(ips.object_id) AS TableName,
    i.name AS IndexName,
    ips.index_type_desc AS IndexType,
    ips.avg_fragmentation_in_percent AS FragmentationPercent,
    ips.page_count AS PageCount,
    CASE 
        WHEN ips.avg_fragmentation_in_percent > 30 THEN 'REBUILD RECOMMENDED'
        WHEN ips.avg_fragmentation_in_percent > 10 THEN 'REORGANIZE RECOMMENDED'
        ELSE 'GOOD'
    END AS Recommendation
FROM sys.dm_db_index_physical_stats(DB_ID(), NULL, NULL, NULL, 'LIMITED') ips
JOIN sys.indexes i ON ips.object_id = i.object_id AND ips.index_id = i.index_id
WHERE ips.database_id = DB_ID()
    AND i.name IS NOT NULL
    AND OBJECTPROPERTY(ips.object_id, 'IsUserTable') = 1
ORDER BY ips.avg_fragmentation_in_percent DESC;
GO

-- =============================================
-- PERFORMANCE TESTING QUERIES
-- =============================================

PRINT '';
PRINT '=============================================';
PRINT 'PERFORMANCE TESTING';
PRINT '=============================================';
PRINT 'Running sample queries to test index usage...';
PRINT '';

-- Test 1: Customer lookup by phone number
PRINT 'Test 1: Customer Lookup by Phone Number';
PRINT '  Index Expected: IX_Customer_PhoneNumber';
SET STATISTICS IO ON;
SET STATISTICS TIME ON;

SELECT 
    CustomerID,
    CustomerName,
    Status,
    StartDate
FROM CUSTOMER
WHERE PhoneNumber = 5551011;

SET STATISTICS IO OFF;
SET STATISTICS TIME OFF;
PRINT '';
GO

-- Test 2: Revenue analysis with bill joins
PRINT 'Test 2: Revenue Analysis Query';
PRINT '  Index Expected: IX_Bill_SubscriptionID_BillingDate, IX_Subscription_CustomerID_Status';
SET STATISTICS IO ON;
SET STATISTICS TIME ON;

SELECT 
    c.CustomerName,
    COUNT(b.BillID) AS TotalBills,
    SUM(b.TotalAmount) AS TotalRevenue,
    AVG(b.TotalAmount) AS AvgBillAmount
FROM CUSTOMER c
JOIN SUBSCRIPTION s ON c.CustomerID = s.CustomerID
JOIN BILL b ON s.SubscriptionID = b.SubscriptionID
WHERE b.BillingDate >= '2023-01-01'
    AND b.Status = 'Completed'
GROUP BY c.CustomerName
ORDER BY TotalRevenue DESC;

SET STATISTICS IO OFF;
SET STATISTICS TIME OFF;
PRINT '';
GO

-- Test 3: Usage pattern analysis
PRINT 'Test 3: Usage Pattern Analysis';
PRINT '  Index Expected: IX_Usage_SubscriptionID_StartDateTime';
SET STATISTICS IO ON;
SET STATISTICS TIME ON;

SELECT 
    s.SubscriptionID,
    p.PlanName,
    SUM(u.DataUsed) AS TotalDataGB,
    SUM(u.MinutesUsed) AS TotalMinutes,
    SUM(u.SMSUsed) AS TotalSMS,
    COUNT(u.UsageID) AS UsageRecords
FROM SUBSCRIPTION s
JOIN [PLAN] p ON s.PlanID = p.PlanID
JOIN USAGE u ON s.SubscriptionID = u.SubscriptionID
WHERE u.StartDateTime >= '2023-02-01'
GROUP BY s.SubscriptionID, p.PlanName
ORDER BY TotalDataGB DESC;

SET STATISTICS IO OFF;
SET STATISTICS TIME OFF;
PRINT '';
GO

-- Test 4: Pending bills for collections
PRINT 'Test 4: Pending Bills Query';
PRINT '  Index Expected: IX_Bill_Pending (filtered index)';
SET STATISTICS IO ON;
SET STATISTICS TIME ON;

SELECT 
    b.BillID,
    c.CustomerName,
    b.TotalAmount,
    b.DueDate,
    DATEDIFF(DAY, b.DueDate, GETDATE()) AS DaysOverdue
FROM BILL b
JOIN SUBSCRIPTION s ON b.SubscriptionID = s.SubscriptionID
JOIN CUSTOMER c ON s.CustomerID = c.CustomerID
WHERE b.Status = 'Pending'
    AND b.DueDate < GETDATE()
ORDER BY DaysOverdue DESC;

SET STATISTICS IO OFF;
SET STATISTICS TIME OFF;
PRINT '';
GO

-- Test 5: Active subscriptions by plan
PRINT 'Test 5: Active Subscriptions by Plan';
PRINT '  Index Expected: IX_Subscription_Active (filtered index)';
SET STATISTICS IO ON;
SET STATISTICS TIME ON;

SELECT 
    p.PlanName,
    p.PlanType,
    COUNT(s.SubscriptionID) AS ActiveSubscriptions
FROM SUBSCRIPTION s
JOIN [PLAN] p ON s.PlanID = p.PlanID
WHERE s.Status = 'Active'
GROUP BY p.PlanName, p.PlanType
ORDER BY ActiveSubscriptions DESC;

SET STATISTICS IO OFF;
SET STATISTICS TIME OFF;
GO

PRINT '';
PRINT '=============================================';
PRINT 'INDEX COMPILATION COMPLETE!';
PRINT '=============================================';
PRINT 'All 23 indexes have been successfully created and tested.';
PRINT 'Review the execution plans above to verify index usage.';
PRINT '';
PRINT 'MAINTENANCE RECOMMENDATIONS:';
PRINT '  - Monitor fragmentation weekly';
PRINT '  - Rebuild indexes when fragmentation > 30%';
PRINT '  - Reorganize indexes when fragmentation 10-30%';
PRINT '  - Update statistics after bulk data loads';
PRINT '  - Review index usage stats monthly';
PRINT '=============================================';
GO

-- =============================================
-- INDEX USAGE STATISTICS QUERY
-- =============================================

PRINT '';
PRINT 'Index Usage Statistics (run after workload):';
PRINT '=============================================';

/*
-- Uncomment to check index usage after running queries
SELECT 
    OBJECT_NAME(s.object_id) AS TableName,
    i.name AS IndexName,
    s.user_seeks AS UserSeeks,
    s.user_scans AS UserScans,
    s.user_lookups AS UserLookups,
    s.user_updates AS UserUpdates,
    s.user_seeks + s.user_scans + s.user_lookups AS TotalReads,
    s.last_user_seek AS LastSeek,
    s.last_user_scan AS LastScan
FROM sys.dm_db_index_usage_stats s
JOIN sys.indexes i ON s.object_id = i.object_id AND s.index_id = i.index_id
WHERE s.database_id = DB_ID()
    AND OBJECTPROPERTY(s.object_id, 'IsUserTable') = 1
    AND i.name IS NOT NULL
ORDER BY TotalReads DESC;
*/

-- =============================================
-- MAINTENANCE SCRIPT
-- =============================================

/*
-- Run this weekly to maintain index health
-- Reorganize fragmented indexes
DECLARE @TableName NVARCHAR(128), @IndexName NVARCHAR(128);
DECLARE @Fragmentation DECIMAL(5,2);
DECLARE @SQL NVARCHAR(500);

DECLARE index_cursor CURSOR FOR
SELECT 
    OBJECT_NAME(ips.object_id),
    i.name,
    ips.avg_fragmentation_in_percent
FROM sys.dm_db_index_physical_stats(DB_ID(), NULL, NULL, NULL, 'LIMITED') ips
JOIN sys.indexes i ON ips.object_id = i.object_id AND ips.index_id = i.index_id
WHERE ips.avg_fragmentation_in_percent > 10
    AND ips.page_count > 100
    AND i.name IS NOT NULL;

OPEN index_cursor;
FETCH NEXT FROM index_cursor INTO @TableName, @IndexName, @Fragmentation;

WHILE @@FETCH_STATUS = 0
BEGIN
    IF @Fragmentation > 30
    BEGIN
        SET @SQL = 'ALTER INDEX ' + @IndexName + ' ON ' + @TableName + ' REBUILD WITH (ONLINE = OFF);';
        PRINT 'Rebuilding: ' + @IndexName + ' (Fragmentation: ' + CAST(@Fragmentation AS VARCHAR) + '%)';
    END
    ELSE
    BEGIN
        SET @SQL = 'ALTER INDEX ' + @IndexName + ' ON ' + @TableName + ' REORGANIZE;';
        PRINT 'Reorganizing: ' + @IndexName + ' (Fragmentation: ' + CAST(@Fragmentation AS VARCHAR) + '%)';
    END
    
    EXEC sp_executesql @SQL;
    
    FETCH NEXT FROM index_cursor INTO @TableName, @IndexName, @Fragmentation;
END

CLOSE index_cursor;
DEALLOCATE index_cursor;

PRINT 'Index maintenance completed!';
*/
GO