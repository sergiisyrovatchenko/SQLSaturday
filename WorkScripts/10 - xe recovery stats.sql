USE [master]
GO

-- DROP SECTION --

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE [name] = N'XE_RecoveryInfo_Job')
    EXEC msdb.dbo.sp_delete_job @job_name = N'XE_RecoveryInfo_Job', @delete_unused_schedule = 1
GO

DROP TABLE IF EXISTS tempdb.dbo.XE_RecoveryInfo
GO

IF EXISTS (SELECT 1 FROM sys.server_event_sessions WHERE [name] = N'XE_App_Recovery')
BEGIN
    IF EXISTS (SELECT 1 FROM sys.dm_xe_sessions WHERE [name] = N'XE_App_Recovery')
        ALTER EVENT SESSION [XE_App_Recovery] ON SERVER STATE = STOP

    DROP EVENT SESSION [XE_App_Recovery] ON SERVER
END
GO

-- CREATE SECTION --

CREATE EVENT SESSION [XE_App_Recovery] ON SERVER
ADD EVENT sqlserver.login (
    ACTION (sqlserver.client_app_name, sqlserver.client_hostname, sqlserver.server_principal_name, sqlserver.database_name, sqlserver.session_id)
    WHERE sqlserver.is_system = 0),

ADD EVENT sqlserver.error_reported (
    ACTION (sqlserver.client_app_name, sqlserver.client_hostname, sqlserver.server_principal_name, sqlserver.database_name, sqlserver.session_id)
    WHERE severity >= 11),

ADD EVENT sqlserver.rpc_completed (
    SET collect_statement = 0, collect_output_parameters = 0, collect_data_stream = 0
    ACTION (sqlserver.client_app_name, sqlserver.client_hostname, sqlserver.server_principal_name, sqlserver.database_name, sqlserver.session_id)
    WHERE sqlserver.is_system = 0 AND object_name <> N'sp_reset_connection'),

ADD EVENT sqlserver.sql_batch_completed (
    ACTION (sqlserver.client_app_name, sqlserver.client_hostname, sqlserver.server_principal_name, sqlserver.database_name, sqlserver.session_id)
    WHERE sqlserver.is_system = 0)

ADD TARGET package0.event_file (SET filename = N'XE_App_Recovery.xel', max_file_size = 512, max_rollover_files = 1) -- ensure that we use only one single XE after (even after recreation)
WITH (MAX_DISPATCH_LATENCY = 5 SECONDS, MAX_MEMORY = 16 MB, EVENT_RETENTION_MODE = ALLOW_SINGLE_EVENT_LOSS, STARTUP_STATE = ON);
GO

ALTER EVENT SESSION [XE_App_Recovery] ON SERVER STATE = START
GO

CREATE TABLE tempdb.dbo.XE_RecoveryInfo (
      [id]             BIGINT         IDENTITY
    , [event_name]     SYSNAME        NOT NULL
    , [event_time_utc] DATETIME2(3)   NOT NULL
    , [app_name]       NVARCHAR(256)  NULL
    , [host_name]      NVARCHAR(256)  NULL
    , [db_name]        SYSNAME        NULL
    , [login_name]     SYSNAME        NULL
    , [session_id]     INT            NULL
    , [status]         INT            NULL
    , [err_number]     INT            NULL
    , [err_message]    NVARCHAR(MAX)  NULL
    , [is_cached]      INT            NULL
    , [file_name]      NVARCHAR(256)  NOT NULL
    , [file_offset]    BIGINT         NOT NULL
    , [result] AS CASE [event_name]
         WHEN 'login'               THEN 'LOGIN_OK'
         WHEN 'error_reported'      THEN CASE WHEN [err_number] IN (18456, 4060, 18452) THEN 'LOGIN_FAIL' ELSE 'QUERY_ERROR' END
         WHEN 'rpc_completed'       THEN CASE [status] WHEN 0 THEN 'QUERY_OK' ELSE 'QUERY_FAIL' END
         WHEN 'sql_batch_completed' THEN CASE [status] WHEN 0 THEN 'QUERY_OK' ELSE 'QUERY_FAIL' END
    END
)
CREATE UNIQUE CLUSTERED INDEX CL_XE_RecoveryInfo ON tempdb.dbo.XE_RecoveryInfo ([id])
GO

USE [msdb]
GO

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE [name] = N'XE_RecoveryInfo_Job')
    EXEC msdb.dbo.sp_delete_job @job_name = N'XE_RecoveryInfo_Job', @delete_unused_schedule = 1;

BEGIN TRANSACTION
DECLARE @ReturnCode INT = 0

IF NOT EXISTS (SELECT name FROM msdb.dbo.syscategories WHERE [name] = N'Data Collector' AND category_class = 1)
BEGIN
    EXEC @ReturnCode = msdb.dbo.sp_add_category @class=N'JOB', @type=N'LOCAL', @name=N'Data Collector'
    IF (@@ERROR <> 0 OR @ReturnCode <> 0) GOTO QuitWithRollback
END

DECLARE @jobId BINARY(16)
EXEC @ReturnCode = msdb.dbo.sp_add_job
      @job_name = N'XE_RecoveryInfo_Job'
    , @enabled = 1
    , @notify_level_eventlog = 0
    , @notify_level_email = 0
    , @notify_level_netsend = 0
    , @notify_level_page = 0
    , @delete_level = 0
    , @description = N'No description available.'
    , @category_name = N'Data Collector'
    , @owner_login_name = N'sa'
    , @job_id = @jobId OUTPUT
IF (@@ERROR <> 0 OR @ReturnCode <> 0) GOTO QuitWithRollback

EXEC @ReturnCode = msdb.dbo.sp_add_jobstep
      @job_id = @jobId
    , @step_name = N'XE_RecoveryInfo_Collector'
    , @step_id = 1
    , @cmdexec_success_code = 0
    , @on_success_action = 1
    , @on_success_step_id = 0
    , @on_fail_action = 2
    , @on_fail_step_id = 0
    , @retry_attempts = 0
    , @retry_interval = 0
    , @os_run_priority = 0
    , @subsystem = N'TSQL'
    , @command = N'
SET QUOTED_IDENTIFIER ON

DECLARE @file NVARCHAR(256)
      , @offset BIGINT

SELECT TOP (1) @file   = [file_name]
             , @offset = [file_offset]
FROM tempdb.dbo.XE_RecoveryInfo WITH(NOLOCK)
ORDER BY [id] DESC

INSERT tempdb.dbo.XE_RecoveryInfo
(
      [event_name]
    , [event_time_utc]
    , [app_name]
    , [host_name]
    , [db_name]
    , [login_name]
    , [session_id]
    , [status]
    , [err_number]
    , [err_message]
    , [is_cached]
    , [file_name]
    , [file_offset]
)
SELECT
      [event_name]     = x.value(''(event/@name)[1]'', ''sysname'')
    , [event_time_utc] = x.value(''(event/@timestamp)[1]'', ''datetime2(3)'')
    , [app_name]       = x.value(''(event/action[@name="client_app_name"]/value)[1]'', ''nvarchar(256)'')
    , [host_name]      = x.value(''(event/action[@name="client_hostname"]/value)[1]'', ''nvarchar(256)'')
    , [db_name]        = x.value(''(event/action[@name="database_name"]/value)[1]'', ''sysname'')
    , [login_name]     = x.value(''(event/action[@name="server_principal_name"]/value)[1]'', ''sysname'')
    , [session_id]     = x.value(''(event/action[@name="session_id"]/value)[1]'', ''int'')
    , [status]         = x.value(''(event/data[@name="result"]/value)[1]'', ''int'')
    , [err_number]     = x.value(''(event/data[@name="error_number"]/value)[1]'', ''int'')
    , [err_message]    = x.value(''(event/data[@name="message"]/value)[1]'', ''nvarchar(max)'')
    , [is_cached]      = x.value(''(event/data[@name="is_cached"]/value)[1]'', ''bit'')
    , [file_name]      = t.[file_name]
    , [file_offset]    = t.[file_offset]
FROM (
    SELECT CAST(event_data AS XML) AS x, [file_name], [file_offset]
    FROM sys.fn_xe_file_target_read_file(N''XE_App_Recovery*.xel'', NULL, @file, @offset)
) AS t
'
    , @database_name=N'master'
    , @flags=0
IF (@@ERROR <> 0 OR @ReturnCode <> 0) GOTO QuitWithRollback

EXEC @ReturnCode = msdb.dbo.sp_update_job @job_id = @jobId, @start_step_id = 1
IF (@@ERROR <> 0 OR @ReturnCode <> 0) GOTO QuitWithRollback

EXEC @ReturnCode = msdb.dbo.sp_add_jobschedule
      @job_id = @jobId
    , @name = N'XE_RecoveryInfo'
    , @enabled = 1
    , @freq_type = 4
    , @freq_interval = 1
    , @freq_subday_type = 2
    , @freq_subday_interval = 10
    , @freq_relative_interval = 0
    , @freq_recurrence_factor = 0
    , @active_start_date = 20261021
    , @active_end_date = 99991231
    , @active_start_time = 0
    , @active_end_time = 235959
    , @schedule_uid = N'99c9f7b7-6115-4e2e-9ae1-476b41233129'
IF (@@ERROR <> 0 OR @ReturnCode <> 0) GOTO QuitWithRollback

EXEC @ReturnCode = msdb.dbo.sp_add_jobserver @job_id = @jobId, @server_name = N'(local)'
IF (@@ERROR <> 0 OR @ReturnCode <> 0) GOTO QuitWithRollback

COMMIT TRANSACTION
GOTO EndSave
QuitWithRollback:
    IF (@@TRANCOUNT > 0) ROLLBACK TRANSACTION
EndSave:
GO

EXEC dbo.sp_start_job @job_name = N'XE_RecoveryInfo_Job'
GO

-- STATS FRESH UPDATED EACH 10S --

SELECT
      [app_name]
    , [host_name]
    , [db_name]
    , [login_name]
    , [first_login_ok]    =   MIN(CASE WHEN [result] = 'LOGIN_OK'    THEN [event_time_utc] END)
    , [last_login_ok]     =   MAX(CASE WHEN [result] = 'LOGIN_OK'    THEN [event_time_utc] END)
    , [login_success]     = COUNT(CASE WHEN [result] = 'LOGIN_OK'    THEN [event_time_utc] END)
    , [first_login_fail]  =   MIN(CASE WHEN [result] = 'LOGIN_FAIL'  THEN [event_time_utc] END)
    , [last_login_fail]   =   MAX(CASE WHEN [result] = 'LOGIN_FAIL'  THEN [event_time_utc] END)
    , [login_fails]       = COUNT(CASE WHEN [result] = 'LOGIN_FAIL'  THEN [event_time_utc] END)
    , [first_query_error] =   MIN(CASE WHEN [result] = 'QUERY_ERROR' THEN [event_time_utc] END)
    , [last_query_error]  =   MAX(CASE WHEN [result] = 'QUERY_ERROR' THEN [event_time_utc] END)
    , [query_errors]      = COUNT(CASE WHEN [result] = 'QUERY_ERROR' THEN [event_time_utc] END)
    , [first_query_fail]  =   MIN(CASE WHEN [result] = 'QUERY_FAIL'  THEN [event_time_utc] END)
    , [last_query_fail]   =   MAX(CASE WHEN [result] = 'QUERY_FAIL'  THEN [event_time_utc] END)
    , [query_fails]       = COUNT(CASE WHEN [result] = 'QUERY_FAIL'  THEN [event_time_utc] END)
    , [first_query_ok]    =   MIN(CASE WHEN [result] = 'QUERY_OK'    THEN [event_time_utc] END)
    , [last_query_ok]     =   MAX(CASE WHEN [result] = 'QUERY_OK'    THEN [event_time_utc] END)
    , [query_success]     = COUNT(CASE WHEN [result] = 'QUERY_OK'    THEN [event_time_utc] END)
    , [events]            = COUNT(*)
    , [unique_sessions]   = COUNT(DISTINCT [session_id])
    , [first_event]       = MIN([event_time_utc])
    , [last_event]        = MAX([event_time_utc])
FROM tempdb.dbo.XE_RecoveryInfo WITH(NOLOCK)
GROUP BY 
      [app_name]
    , [host_name]
    , [db_name]
    , [login_name]