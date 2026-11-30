-- Additional database-side sentinel. Client must also verify DEV project_id.
do $assert_dev$
begin
 if current_user <> 'postgres' or not exists(
   select 1 from youth_campus_dev.environment
   where project_id='byxpuzwamddaemzdquwu'
     and baseline_version='production-metadata-2026-11-30'
 ) then
  raise exception 'Not the prepared youth-campus-dev baseline';
 end if;
end;
$assert_dev$;
