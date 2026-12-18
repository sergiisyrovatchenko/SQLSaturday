/*
    SET QUOTED_IDENTIFIER ON
    SET LOCK_TIMEOUT 900000

    ALTER INDEX [IndexName] ON [dbo].[TableName] REBUILD WITH (ONLINE = ON, DATA_COMPRESSION = PAGE, MAXDOP = 1, RESUMABLE = ON)
    ALTER INDEX [IndexName] ON [dbo].[TableName] RESUME WITH (MAXDOP = 1)
    ALTER INDEX [IndexName] ON [dbo].[TableName] ABORT
*/

SET NOCOUNT ON
SET ARITHABORT ON
SET NUMERIC_ROUNDABORT OFF
SET STATISTICS IO, TIME OFF

DROP TABLE IF EXISTS #tblDatabases
 
CREATE TABLE #tblDatabases ([db_id] INT NOT NULL PRIMARY KEY)

DECLARE @sql NVARCHAR(MAX) = 'INSERT INTO #tblDatabases ([db_id])
' + STUFF((
    SELECT '
UNION
SELECT ' + CAST(database_id AS NVARCHAR(256)) + ' FROM ' + QUOTENAME([name]) + '.sys.index_resumable_operations AS r WITH (NOLOCK)'
    FROM sys.databases WITH(NOLOCK)
    WHERE [state] = 0
        AND ISNULL(HAS_DBACCESS([name]), 0) = 1
    FOR XML PATH(''), TYPE).value('(./text())[1]', 'NVARCHAR(MAX)'), 1, 7, '')

EXEC sys.sp_executesql @sql

DROP TABLE IF EXISTS #tblIndexResumableOperations

CREATE TABLE #tblIndexResumableOperations (
      [%]              DECIMAL(32, 6)
    , [curr_size_mb]   DECIMAL(32, 2)
    , [old_size_mb]    DECIMAL(32, 2)
    , [object_name]    NVARCHAR(256)
    , [index_name]     NVARCHAR(256)
    , [sql_text]       NVARCHAR(MAX)
    , [partition]      INT
    , [state]          NVARCHAR(256)
    , [start_time]     DATETIME
    , [pause_time]     DATETIME
    , [total_time_min] INT
    , [max_dop]        INT
    , [db_name]        NVARCHAR(256)
    , [db_log_mb]      BIGINT
    , [db_log_used_mb] BIGINT
)

SET @sql = STUFF((
    SELECT '
USE ' + QUOTENAME(DB_NAME([db_id])) + '
 
INSERT INTO #tblIndexResumableOperations (
      [%]
    , [curr_size_mb]
    , [old_size_mb]
    , [object_name]
    , [index_name]
    , [sql_text]
    , [partition]
    , [state]
    , [start_time]
    , [pause_time]
    , [total_time_min]
    , [max_dop]
    , [db_name]
    , [db_log_mb]
    , [db_log_used_mb]
)
SELECT r.[percent_complete]
     , r.[page_count] * 8. / 1024
     , s.[old_size_mb]
     , o.[name]
     , r.[name]
     , r.[sql_text]
     , r.[partition_number]
     , r.[state_desc]
     , r.[start_time]
     , r.[last_pause_time]
     , r.[total_execution_time]
     , r.[last_max_dop_used]
     , DB_NAME()
     , ds.[db_log_mb]
     , ds.[db_log_used_mb]
FROM sys.index_resumable_operations AS r WITH (NOLOCK)
JOIN sys.objects                    AS o WITH (NOLOCK) ON o.[object_id] = r.[object_id]
OUTER APPLY (
    SELECT [old_size_mb] = SUM(a.[total_pages]) * 8. / 1024
    FROM sys.partitions       AS p WITH (NOLOCK)
    JOIN sys.allocation_units AS a WITH (NOLOCK) ON p.[partition_id] = a.[container_id]
    WHERE r.[object_id] = p.[object_id]
        AND r.[index_id] = p.[index_id]
        AND (r.[partition_number] IS NULL OR r.[partition_number] = p.[partition_number])
) AS s
CROSS APPLY (
    SELECT [db_log_mb]      = SUM(CAST([size] AS BIGINT)) * 8 / 1024
         , [db_log_used_mb] = SUM(CAST(FILEPROPERTY([name], ''SpaceUsed'') AS BIGINT)) * 8 / 1024
    FROM sys.database_files WITH (NOLOCK)
    WHERE [type] = 1
) AS ds;
'
    FROM #tblDatabases AS d
    FOR XML PATH(''), TYPE).value('(./text())[1]', 'NVARCHAR(MAX)'), 1, 2, '')

EXEC sys.sp_executesql @sql

SELECT [%]              = t.[%]
     , [curr_size_mb]   = REPLACE(FORMAT(t.[curr_size_mb], 'N0'), ',', '.')
     , [old_size_mb]    = REPLACE(FORMAT(t.[old_size_mb], 'N0'), ',', '.')
     , [object_name]    = t.[object_name]
     , [index_name]     = t.[index_name]
     , [sql_text]       = t.[sql_text]
     , [partition]      = t.[partition]
     , [state]          = t.[state]
     , [start_time]     = t.[start_time]
     , [pause_time]     = t.[pause_time]
     , [total_time_min] = t.[total_time_min]
     , [max_dop]        = t.[max_dop]
     , [db_name]        = t.[db_name]
     , [log_reuse_wait] = d.[log_reuse_wait_desc]
     , [size_mb]        = REPLACE(FORMAT(t.[db_log_mb], 'N0'), ',', '.')
     , [used_size_mb]   = REPLACE(FORMAT(t.[db_log_used_mb], 'N0'), ',', '.')
     , [free_size_mb]   = REPLACE(FORMAT(t.[db_log_mb] - t.[db_log_used_mb], 'N0'), ',', '.')
FROM #tblIndexResumableOperations AS t
JOIN sys.databases                AS d WITH (NOLOCK) ON d.[name] = t.[db_name]