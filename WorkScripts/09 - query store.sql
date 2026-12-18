SELECT * FROM sys.database_query_store_options

------------------------------------------------------------------------------------------------

SELECT [query_id]              = dd.[query_id]
     , [query_sql_text]        = TRY_CAST('<?query --' + CHAR(13) + t.[query_sql_text] + CHAR(13) + '--?>' AS XML)
     , [object_id]             = OBJECT_NAME(q.[object_id])
     , [bad_query_plan]        = TRY_CAST(bp.[query_plan] AS XML)
     , [bad_plan_executions]   = dd.[bad_plan_executions]
     , [bad_plan_errors]       = dd.[bad_plan_errors]
     , [bad_plan_avg_time_ms]  = CAST(dd.[bad_plan_avg_time] / 1000 AS BIGINT)
     , [good_query_plan]       = TRY_CAST(gp.[query_plan] AS XML)
     , [good_plan_executions]  = dd.[good_plan_executions]
     , [good_plan_errors]      = dd.[good_plan_errors]
     , [good_plan_avg_time_ms] = CAST(dd.[good_plan_avg_time] / 1000 AS BIGINT)
FROM sys.dm_db_tuning_recommendations AS tt WITH(NOLOCK)
CROSS APPLY OPENJSON(tt.[details], '$.planForceDetails')
    WITH (
          [query_id]             BIGINT '$.queryId'
        , [bad_plan_id]          BIGINT '$.regressedPlanId'
        , [bad_plan_executions]  BIGINT '$.regressedPlanExecutionCount'
        , [bad_plan_errors]      BIGINT '$.regressedPlanErrorCount'
        , [bad_plan_avg_time]    FLOAT  '$.regressedPlanCpuTimeAverage'
        , [good_plan_id]         BIGINT '$.recommendedPlanId'
        , [good_plan_executions] BIGINT '$.recommendedPlanExecutionCount'
        , [good_plan_errors]     BIGINT '$.recommendedPlanErrorCount'
        , [good_plan_avg_time]   FLOAT  '$.recommendedPlanCpuTimeAverage'
    ) AS dd
JOIN sys.query_store_query      AS q WITH(NOLOCK, FORCESEEK) ON dd.[query_id] = q.[query_id]
JOIN sys.query_store_query_text AS t WITH(NOLOCK, FORCESEEK) ON q.[query_text_id] = t.[query_text_id]
JOIN sys.query_store_plan       AS bp WITH(NOLOCK, FORCESEEK) ON dd.[bad_plan_id] = bp.[plan_id]
JOIN sys.query_store_plan       AS gp WITH(NOLOCK, FORCESEEK) ON dd.[bad_plan_id] = gp.[plan_id]
WHERE JSON_VALUE(tt.[state], '$.currentValue') = 'Active'
ORDER BY dd.[bad_plan_executions] * dd.[bad_plan_avg_time] DESC

------------------------------------------------------------------------------------------------

DECLARE @StartDate DATETIME = DATEADD(DAY, -30, GETUTCDATE())
      , @EndDate   DATETIME = GETUTCDATE()

SELECT [query_id]        = q.[query_id]
     , [query_sql_text]  = TRY_CAST('<?query --' + CHAR(13) + t.[query_sql_text] + CHAR(13) + '--?>' AS XML)
     , [object_id]       = OBJECT_NAME(q.[object_id])
     , [period]          = i.[start_time]
     , [error_type]      = s.[execution_type_desc]
     , [executions]      = s.[count_executions]
     , [avg_duration_ms] = CAST(s.[avg_duration] / 1000 AS BIGINT)
     , [min_duration_ms] = s.[min_duration] / 1000
     , [max_duration_ms] = s.[max_duration] / 1000
     --, [query_plan]    = TRY_CAST(p.[query_plan] AS XML)
FROM sys.query_store_runtime_stats_interval AS i WITH(NOLOCK)
JOIN sys.query_store_runtime_stats          AS s WITH(NOLOCK) ON i.[runtime_stats_interval_id] = s.[runtime_stats_interval_id]
JOIN sys.query_store_plan                   AS p WITH(NOLOCK) ON s.[plan_id] = p.[plan_id]
JOIN sys.query_store_query                  AS q WITH(NOLOCK) ON p.[query_id] = q.[query_id]
JOIN sys.query_store_query_text             AS t WITH(NOLOCK) ON q.[query_text_id] = t.[query_text_id]
WHERE i.[start_time] >= @StartDate
    AND i.[start_time] < @EndDate
    AND s.[execution_type] IN (3, 4)
ORDER BY i.[start_time] DESC

------------------------------------------------------------------------------------------------

DECLARE @StartDate DATETIME = DATEADD(DAY, -30, GETUTCDATE())
      , @EndDate   DATETIME = GETUTCDATE()

DECLARE @min_interval_id BIGINT
      , @max_interval_id BIGINT

SELECT @min_interval_id = MIN(i.runtime_stats_interval_id)
     , @max_interval_id = MAX(i.runtime_stats_interval_id)
FROM sys.query_store_runtime_stats_interval AS i WITH(NOLOCK)
WHERE i.[start_time] >= @StartDate
    AND i.[start_time] < @EndDate

DROP TABLE IF EXISTS #query_store_wait_stats

SELECT [plan_id]             = ss.[plan_id]
     , [CPU]                 = SUM(CASE WHEN ss.[wait_category] IN (1,2) THEN ss.[total_query_wait_time_ms] END)
     , [LCK_M_%]             = SUM(CASE WHEN ss.[wait_category] = 3      THEN ss.[total_query_wait_time_ms] END)
     , [LATCH_%]             = SUM(CASE WHEN ss.[wait_category] = 4      THEN ss.[total_query_wait_time_ms] END)
     , [PAGELATCH_%]         = SUM(CASE WHEN ss.[wait_category] = 5      THEN ss.[total_query_wait_time_ms] END)
     , [PAGEIOLATCH_%]       = SUM(CASE WHEN ss.[wait_category] = 6      THEN ss.[total_query_wait_time_ms] END)
     , [Tran Log IO]         = SUM(CASE WHEN ss.[wait_category] = 14     THEN ss.[total_query_wait_time_ms] END)
     , [ASYNC_NETWORK_IO]    = SUM(CASE WHEN ss.[wait_category] = 15     THEN ss.[total_query_wait_time_ms] END)
     , [Parallelism]         = SUM(CASE WHEN ss.[wait_category] = 16     THEN ss.[total_query_wait_time_ms] END)
     , [Memory]              = SUM(CASE WHEN ss.[wait_category] = 17     THEN ss.[total_query_wait_time_ms] END)
INTO #query_store_wait_stats
FROM sys.query_store_wait_stats AS ss WITH(NOLOCK)
WHERE ss.[runtime_stats_interval_id] BETWEEN @min_interval_id AND @max_interval_id
    AND ss.[wait_category] in (1,2,3,4,5,6,7,14,15,16,17)
    AND ss.[total_query_wait_time_ms] > 0
GROUP BY ss.[plan_id]

DROP TABLE IF EXISTS #query_store_runtime_stats

SELECT [plan_id]              = s.[plan_id]
     , [first_execution_time] = CAST(MIN(s.[first_execution_time]) AS DATETIME)
     , [last_execution_time]  = CAST(MAX(s.[last_execution_time]) AS DATETIME)
     , [executions]           = SUM(s.[count_executions])
     , [errors]               = SUM(CASE WHEN s.[execution_type] IN (3, 4) THEN s.[count_executions] ELSE 0 END)
     , [total_duration_ms]    = SUM(CAST(s.[count_executions] * (s.[avg_duration] / 1000) AS BIGINT))
     , [avg_dutation_ms]      = CAST(AVG(s.[avg_duration] / 1000) AS BIGINT)
     , [min_duration_ms]      = MIN(s.[min_duration] / 1000)
     , [max_duration_ms]      = MAX(s.[max_duration] / 1000)
     , [total_cpu_time_ms]    = SUM(CAST(s.[count_executions] * (s.[avg_cpu_time] / 1000) AS BIGINT))
     , [avg_cpu_time_ms]      = CAST(AVG(s.[avg_cpu_time] / 1000) AS BIGINT)
     , [min_cpu_time_ms]      = MIN(s.[min_cpu_time] / 1000)
     , [max_cpu_time_ms]      = MAX(s.[max_cpu_time] / 1000)
     , [total_io_reads]       = SUM(CAST(s.[count_executions] * s.[avg_logical_io_reads] AS BIGINT))
     , [avg_io_reads]         = CAST(AVG(s.[avg_logical_io_reads]) AS BIGINT)
     , [min_io_reads]         = MIN(s.[min_logical_io_reads])
     , [max_io_reads]         = MAX(s.[max_logical_io_reads])
INTO #query_store_runtime_stats
FROM sys.query_store_runtime_stats AS s WITH(NOLOCK)
WHERE s.[runtime_stats_interval_id] BETWEEN @min_interval_id AND @max_interval_id
GROUP BY s.[plan_id]

SELECT [query_id]              = q.[query_id]
     , [query_sql_text]        = TRY_CAST('<?query --' + CHAR(13) + t.[query_sql_text] + CHAR(13) + '--?>' AS XML)
     , [object_id]             = OBJECT_NAME(q.[object_id])
     , [query_plan]            = TRY_CAST(p.[query_plan] AS XML)
     , [first_execution_time]  = s.[first_execution_time]
     , [last_execution_time]   = s.[last_execution_time]
     , [executions]            = s.[executions]
     , [errors]                = s.[errors]
     , [total_duration_ms]     = s.[total_duration_ms]
     , [avg_dutation_ms]       = s.[avg_dutation_ms]
     , [min_duration_ms]       = s.[min_duration_ms]
     , [max_duration_ms]       = s.[max_duration_ms]
     , [total_cpu_time_ms]     = s.[total_cpu_time_ms]
     , [avg_cpu_time_ms]       = s.[avg_cpu_time_ms]
     , [min_cpu_time_ms]       = s.[min_cpu_time_ms]
     , [max_cpu_time_ms]       = s.[max_cpu_time_ms]
     , [total_io_reads]        = s.[total_io_reads]
     , [avg_io_reads]          = s.[avg_io_reads]
     , [min_io_reads]          = s.[min_io_reads]
     , [max_io_reads]          = s.[max_io_reads]
     , [compiles]              = p.[count_compiles]
     , [last_compile_duration] = CAST(p.[last_compile_duration] / 1000 AS BIGINT)
     , ss.*
FROM #query_store_runtime_stats   AS s WITH(NOLOCK)
JOIN sys.query_store_plan         AS p WITH(NOLOCK) ON s.[plan_id] = p.[plan_id]
JOIN sys.query_store_query        AS q WITH(NOLOCK) ON p.[query_id] = q.[query_id]
JOIN sys.query_store_query_text   AS t WITH(NOLOCK) ON q.[query_text_id] = t.[query_text_id]
LEFT JOIN #query_store_wait_stats AS ss             ON ss.[plan_id] = s.[plan_id]
ORDER BY s.[total_duration_ms] DESC