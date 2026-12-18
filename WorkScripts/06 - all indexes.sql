SET NOCOUNT ON
SET ARITHABORT ON
SET NUMERIC_ROUNDABORT OFF
SET STATISTICS IO, TIME OFF
SET TRAN ISOLATION LEVEL READ UNCOMMITTED

DECLARE @DatabaseNames NVARCHAR(MAX) --= N'DB1,DB2'
      , @ObjectNames   NVARCHAR(MAX) --= N'tblTable1,tblTable2'

DROP TABLE IF EXISTS #tblObjectNames

SELECT DISTINCT TRIM(ss.[value]) AS [value]
INTO #tblObjectNames
FROM STRING_SPLIT(@ObjectNames, ',') AS ss

DROP TABLE IF EXISTS #tblIndexesTemp

CREATE TABLE #tblIndexesTemp (
      [db_name]                  NVARCHAR(256)  NOT NULL
    , [object_id]                BIGINT         NOT NULL
    , [filegroup_name]           NVARCHAR(1024) NOT NULL
    , [schema_name]              NVARCHAR(256)  NOT NULL
    , [object_name]              NVARCHAR(256)  NOT NULL
    , [index_name]               NVARCHAR(256)  NULL
    , [index_columns]            NVARCHAR(MAX)  NULL
    , [includes]                 NVARCHAR(MAX)  NULL
    , [index_type]               NVARCHAR(128)  NOT NULL
    , [size_mb]                  DECIMAL(32, 2) NULL
    , [uncompressed_size_mb]     DECIMAL(32, 2) NULL
    , [unused_space_mb]          DECIMAL(32, 2) NULL
    , [row_count]                BIGINT         NULL
    , [partition_count]          BIGINT         NULL
    , [total_seeks]              BIGINT         NULL
    , [total_scans]              BIGINT         NULL
    , [total_lookups]            BIGINT         NULL
    , [total_updates]            BIGINT         NULL
    , [last_read]                SMALLDATETIME  NULL
    , [last_write]               SMALLDATETIME  NULL
    , [is_pk]                    BIT            NULL
    , [is_unique]                BIT            NOT NULL
    , [is_disabled]              BIT            NOT NULL
    , [is_unused]                BIT            NOT NULL
    , [fill_factor]              TINYINT        NULL
    , [filter_definition]        NVARCHAR(MAX)  NULL
    , [create_date]              SMALLDATETIME  NOT NULL
    , [modify_date]              SMALLDATETIME  NOT NULL
    , [stats_date]               SMALLDATETIME  NULL
    , [rows_during_stats_update] BIGINT         NULL
    , [rows_sampled]             BIGINT         NULL
    , [steps]                    INT            NULL
    , [modification_counter]     BIGINT         NULL
)
 
DECLARE @database_name NVARCHAR(256)

DECLARE cur CURSOR FOR
    SELECT d.[name]
    FROM sys.databases AS d WITH (NOLOCK)
    WHERE d.[state] = 0
        AND ISNULL(HAS_DBACCESS(d.[name]), 0) = 1
        AND d.[name] <> 'tempdb'
        AND (ISNULL(@DatabaseNames, '') = '' OR d.[name] IN (SELECT TRIM(ss.[value]) FROM STRING_SPLIT(@DatabaseNames, ',') AS ss))

OPEN cur

FETCH NEXT FROM cur INTO @database_name

WHILE @@FETCH_STATUS = 0 BEGIN

    DECLARE @sql NVARCHAR(MAX) = CONCAT(
                                           CAST(' ' AS NVARCHAR(MAX)), '
USE ', QUOTENAME(@database_name), ';

INSERT INTO #tblIndexesTemp (
      [db_name]
    , [object_id]
    , [filegroup_name]
    , [schema_name]
    , [object_name]
    , [index_name]
    , [index_columns]
    , [includes]
    , [index_type]
    , [size_mb]
    , [uncompressed_size_mb]
    , [unused_space_mb]
    , [row_count]
    , [partition_count]
    , [total_seeks]
    , [total_scans]
    , [total_lookups]
    , [total_updates]
    , [last_read]
    , [last_write]
    , [is_pk]
    , [is_unique]
    , [is_disabled]
    , [is_unused]
    , [fill_factor]
    , [filter_definition]
    , [create_date]
    , [modify_date]
    , [stats_date]
    , [rows_during_stats_update]
    , [rows_sampled]
    , [steps]
    , [modification_counter]
)
SELECT [db_name]                  = DB_NAME()
     , [object_id]                = i.[object_id]
     , [filegroup_name]           = IIF(ds1.[name] = ds2.[name], ds1.[name], CONCAT(ds1.[name], '', '', ds2.[name]))
     , [schema_name]              = s.[name]
     , [object_name]              = o.[name]
     , [index_name]               = i.[name]
     , [index_columns]            = STUFF(
                                    (
                                        SELECT CONCAT('', '' , COL_NAME(ic.[object_id], ic.[column_id]), IIF(ic.[is_descending_key] = 1, '' DESC'', ''''))
                                        FROM sys.index_columns AS ic WITH (NOLOCK)
                                        WHERE ic.[object_id] = i.[object_id]
                                            AND ic.[index_id] = i.[index_id]
                                            AND ic.[is_included_column] = 0
                                        FOR XML PATH('''')
                                    ) , 1, 2, '''')
     , [includes]                 = STUFF((
                                        SELECT CONCAT('', '', COL_NAME(ic.[object_id], ic.[column_id]))
                                        FROM sys.index_columns AS ic WITH (NOLOCK)
                                        WHERE ic.[object_id] = i.[object_id]
                                            AND ic.[index_id] = i.[index_id]
                                            AND ic.[is_included_column] = 1
                                            AND i.[type] <> 5
                                        FOR XML PATH('''')
                                    ) , 1, 2, '''')
     , [index_type]               = i.[type_desc]
     , [size_mb]                  = p.[size_mb]
     , [uncompressed_size_mb]     = p.[uncompressed_size_mb]
     , [unused_space_mb]          = p.[unused_space_mb]
     , [row_count]                = p.[row_count]
     , [partition_count]          = p.[partition_count]
     , [total_seeks]              = us.[user_seeks]
     , [total_scans]              = us.[user_scans]
     , [total_lookups]            = us.[user_lookups]
     , [total_updates]            = us.[user_updates]
     , [last_read]                = (
                                        SELECT MAX(t.[last_action])
                                        FROM (
                                            VALUES (us.[last_user_seek])
                                                  ,(us.[last_user_scan])
                                                  ,(us.[last_user_lookup])
                                        ) t ([last_action])
                                    )
     , [last_write]               = us.[last_user_update]
     , [is_pk]                    = ISNULL(i.[is_primary_key], 0)
     , [is_unique]                = ISNULL(i.[is_unique], 0)
     , [is_disabled]              = ISNULL(i.[is_disabled], 0)
     , [is_unused]                = (
                                        SELECT IIF(SUM(ISNULL(t.[user_operations], 0)) = 0, 1, 0)
                                        FROM (
                                            VALUES (us.[user_seeks])
                                                  ,(us.[user_scans])
                                                  ,(us.[user_lookups])
                                                  ,(us.[user_updates])
                                        ) t ([user_operations])
                                    )
     , [fill_factor]              = i.[fill_factor]
     , [filter_definition]        = i.[filter_definition]
     , [create_date]              = o.[create_date]
     , [modify_date]              = o.[modify_date]
     , [stats_date]               = dd.[last_updated]
     , [rows_during_stats_update] = dd.[rows]
     , [rows_sampled]             = dd.[rows_sampled]
     , [steps]                    = dd.[steps]
     , [modification_counter]     = dd.[modification_counter]
FROM
    sys.indexes                                                         AS i WITH (NOLOCK)
    JOIN sys.objects                                                    AS o WITH (NOLOCK) ON i.[object_id] = o.[object_id]
    JOIN sys.schemas                                                    AS s WITH (NOLOCK) ON s.[schema_id] = o.[schema_id]
    LEFT JOIN (
        SELECT [object_id]            = p.[object_id]
             , [index_id]             = p.[index_id]
             , [partition_count]      = COUNT_BIG(DISTINCT p.[partition_id])
             , [size_mb]              = CAST(SUM(a.[total_pages]) * 8. / 1024 AS DECIMAL(18, 2))
             , [uncompressed_size_mb] = CAST(SUM(IIF(p.[data_compression] = 0, a.[total_pages], 0)) * 8. / 1024 AS DECIMAL(18, 2))
             , [unused_space_mb]      = CAST(SUM(a.[total_pages] - a.[used_pages]) * 8. / 1024 AS DECIMAL(18, 2))
             , [row_count]            = SUM(CASE WHEN a.[type] = 1 THEN p.[rows] END)
             , [min_data_space_id]    = MIN(a.[data_space_id])
             , [max_data_space_id]    = MAX(a.[data_space_id])
        FROM sys.partitions       AS p WITH (NOLOCK)
        JOIN sys.allocation_units AS a WITH (NOLOCK) ON p.[partition_id] = a.[container_id]
        GROUP BY p.[object_id]
               , p.[index_id]
    ) AS p ON p.[object_id] = i.[object_id]
          AND p.[index_id] = i.[index_id]
    LEFT JOIN sys.data_spaces             AS ds1 WITH (NOLOCK) ON ds1.[data_space_id] = p.[min_data_space_id]
    LEFT JOIN sys.data_spaces             AS ds2 WITH (NOLOCK) ON ds2.[data_space_id] = p.[max_data_space_id]
    LEFT JOIN sys.dm_db_index_usage_stats AS us  WITH (NOLOCK) ON us.[index_id] = i.[index_id]
                                               AND i.[object_id] = us.[object_id]
                                               AND us.[database_id] = DB_ID()
    OUTER APPLY sys.dm_db_stats_properties(i.[object_id], i.[index_id]) AS dd
WHERE
    o.[type] IN (''U'')
    AND i.[type] NOT IN (3, 4)
    AND (
            NOT EXISTS(SELECT * FROM #tblObjectNames)
        OR
            EXISTS(SELECT * FROM #tblObjectNames AS ss WHERE ss.[value] COLLATE DATABASE_DEFAULT = o.[name] COLLATE DATABASE_DEFAULT)
    )
OPTION (MAXDOP 1);'
                                       )

    EXEC sys.sp_executesql @sql

    FETCH NEXT FROM cur INTO @database_name
END

CLOSE cur
DEALLOCATE cur

DROP TABLE IF EXISTS #tblIndexes

CREATE TABLE #tblIndexes (
      [total_size_mb]            DECIMAL(32, 0) NOT NULL
    , [db_name]                  NVARCHAR(256)  NOT NULL
    , [filegroup_name]           NVARCHAR(1024) NOT NULL
    , [schema_name]              NVARCHAR(256)  NOT NULL
    , [object_name]              NVARCHAR(256)  NOT NULL
    , [index_name]               NVARCHAR(256)  NULL
    , [index_columns]            NVARCHAR(MAX)  NULL
    , [includes]                 NVARCHAR(MAX)  NULL
    , [index_type]               NVARCHAR(128)  NOT NULL
    , [size_mb]                  DECIMAL(32, 2) NULL
    , [uncompressed_size_mb]     DECIMAL(32, 2) NULL
    , [unused_space_mb]          DECIMAL(32, 2) NULL
    , [row_count]                BIGINT         NULL
    , [partition_count]          BIGINT         NULL
    , [total_seeks]              BIGINT         NULL
    , [total_scans]              BIGINT         NULL
    , [total_lookups]            BIGINT         NULL
    , [total_updates]            BIGINT         NULL
    , [last_read]                SMALLDATETIME  NULL
    , [last_write]               SMALLDATETIME  NULL
    , [is_pk]                    BIT            NULL
    , [is_unique]                BIT            NOT NULL
    , [is_unused]                BIT            NOT NULL
    , [filter_definition]        NVARCHAR(MAX)  NULL
    , [overlaped_index]          NVARCHAR(256)  NULL
    , [is_fully_duplicated]      BIT            NULL
    , [is_disabled]              BIT            NOT NULL
    , [fill_factor]              TINYINT        NULL
    , [create_date]              SMALLDATETIME  NOT NULL
    , [modify_date]              SMALLDATETIME  NOT NULL
    , [stats_date]               SMALLDATETIME  NULL
    , [rows_during_stats_update] BIGINT         NULL
    , [rows_sampled]             BIGINT         NULL
    , [rows_sampled_%]           DECIMAL(32, 2) NULL
    , [steps]                    INT            NULL
    , [modification_counter]     BIGINT         NULL
)

INSERT INTO #tblIndexes (
      [total_size_mb]
    , [db_name]
    , [filegroup_name]
    , [schema_name]
    , [object_name]
    , [index_name]
    , [index_columns]
    , [includes]
    , [index_type]
    , [size_mb]
    , [uncompressed_size_mb]
    , [unused_space_mb]
    , [row_count]
    , [partition_count]
    , [total_seeks]
    , [total_scans]
    , [total_lookups]
    , [total_updates]
    , [last_read]
    , [last_write]
    , [is_pk]
    , [is_unique]
    , [is_unused]
    , [filter_definition]
    , [overlaped_index]
    , [is_fully_duplicated]
    , [is_disabled]
    , [fill_factor]
    , [create_date]
    , [modify_date]
    , [stats_date]
    , [rows_during_stats_update]
    , [rows_sampled]
    , [rows_sampled_%]
    , [steps]
    , [modification_counter]
)
SELECT [total_size_mb]            = SUM(ti.[size_mb]) OVER (PARTITION BY ti.[db_name], ti.[object_id])
     , [db_name]                  = ti.[db_name]
     , [filegroup_name]           = ti.[filegroup_name]
     , [schema_name]              = ti.[schema_name]
     , [object_name]              = ti.[object_name]
     , [index_name]               = ti.[index_name]
     , [index_columns]            = ti.[index_columns]
     , [includes]                 = ti.[includes]
     , [index_type]               = ti.[index_type]
     , [size_mb]                  = ti.[size_mb]
     , [uncompressed_size_mb]     = ti.[uncompressed_size_mb]
     , [unused_space_mb]          = ti.[unused_space_mb]
     , [row_count]                = ti.[row_count]
     , [partition_count]          = ti.[partition_count]
     , [total_seeks]              = ti.[total_seeks]
     , [total_scans]              = ti.[total_scans]
     , [total_lookups]            = ti.[total_lookups]
     , [total_updates]            = ti.[total_updates]
     , [last_read]                = ti.[last_read]
     , [last_write]               = ti.[last_write]
     , [is_pk]                    = ti.[is_pk]
     , [is_unique]                = ti.[is_unique]
     , [is_unused]                = ti.[is_unused]
     , [filter_definition]        = ti.[filter_definition]
     , [overlaped_index]          = ti2.[overlaped_index]
     , [is_fully_duplicated]      = ti2.[is_fully_duplicated]
     , [is_disabled]              = ti.[is_disabled]
     , [fill_factor]              = ti.[fill_factor]
     , [create_date]              = ti.[create_date]
     , [modify_date]              = ti.[modify_date]
     , [stats_date]               = ti.[stats_date]
     , [rows_during_stats_update] = ti.[rows_during_stats_update]
     , [rows_sampled]             = ti.[rows_sampled]
     , [rows_sampled_%]           = CAST((ti.[rows_sampled] * 100.) / ti.[rows_during_stats_update] AS DECIMAL(32, 2))
     , [steps]                    = ti.[steps]
     , [modification_counter]     = ti.[modification_counter]
FROM #tblIndexesTemp AS ti
OUTER APPLY (
    SELECT TOP (1) [overlaped_index]     = IIF(LEN(ti.[index_columns]) < LEN(ti2.[index_columns]), ti.[index_name], ti2.[index_name])
                 , [is_fully_duplicated] = IIF(ti.[index_columns] = ti2.[index_columns], 1, 0)
    FROM  #tblIndexesTemp AS ti2
    WHERE ti.[db_name] = ti2.[db_name]
        AND ti.[object_id] = ti2.[object_id]
        AND ti.[index_name] <> ti2.[index_name]
        AND ti.[is_disabled] = 0
        AND ti2.[is_disabled] = 0
        AND ISNULL(ti.filter_definition, '') = ISNULL(ti2.filter_definition, '')
        AND (
                ti.[index_columns] = ti2.[index_columns]
                OR ', ' + ti.[index_columns] + ', ' LIKE ', ' + ti2.[index_columns] + ', %'
                OR ', ' + ti2.[index_columns] + ', ' LIKE ', ' + ti.[index_columns] + ', %'
            )
) AS ti2

SELECT
      CASE WHEN [index_type] = 'HEAP' THEN
          CONCAT('ALTER TABLE [' , [schema_name], '].[', [object_name], '] REBUILD WITH (DATA_COMPRESSION = PAGE, MAXDOP = 1)')
      ELSE
          CONCAT('ALTER INDEX [' , [index_name], '] ON [', [schema_name], '].[', [object_name], '] REBUILD WITH (ONLINE = ON, DATA_COMPRESSION = PAGE, MAXDOP = 1, RESUMABLE = ON)')
      END
    , [total_size_mb]
    , [db_name]
    , [filegroup_name]
    , [schema_name]
    , [object_name]
    , [index_name]
    , [index_columns]
    , [includes]
    , [index_type]
    , [size_mb]
    , [uncompressed_size_mb]
    , [unused_space_mb]
    , [row_count]
    , [partition_count]
    , [total_seeks]
    , [total_scans]
    , [total_lookups]
    , [total_updates]
    , [last_read]
    , [last_write]
    , [is_pk]
    , [is_unique]
    , [is_unused]
    , [filter_definition]
    , [overlaped_index]
    , [is_fully_duplicated]
    , [is_disabled]
    , [fill_factor]
    , [create_date]
    , [modify_date]
    , [stats_date]
    , [rows_during_stats_update]
    , [rows_sampled]
    , [rows_sampled_%]
    , [steps]
    , [modification_counter]
FROM #tblIndexes
WHERE [row_count] > 0
ORDER BY [total_size_mb] DESC
       , [schema_name]
       , [object_name]
       , [index_columns]