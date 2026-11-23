param(
  [Parameter(Mandatory = $true)]
  [ValidateSet('Enable', 'Disable')]
  [string]$Action
)

$ErrorActionPreference = 'Stop'
$dockerContext = 'desktop-linux'
$localDb = 'supabase_db_Yap_chat'
$dockerEndpoint = docker context inspect $dockerContext --format '{{ .Endpoints.docker.Host }}'
if ($LASTEXITCODE -ne 0 -or $dockerEndpoint -ne 'npipe:////./pipe/dockerDesktopLinuxEngine') {
  throw 'Expected the local Docker Desktop engine.'
}
$project = docker --context $dockerContext inspect $localDb --format '{{index .Config.Labels "com.supabase.cli.project"}}'
if ($LASTEXITCODE -ne 0 -or $project -ne 'Yap_chat') {
  throw 'Expected the local YapChat Supabase database container.'
}

$localHourlyPatch = @'
do $override$
declare
  definition text := pg_get_functiondef('private.consume_feed_quota(text)'::regprocedure);
  quota_branch text := $branch$if requested_operation='post_create' then$branch$;
  bypass_branch text := quota_branch || $branch$
    if (auth.jwt()->'app_metadata'->>'feed_lab_enforce_hourly_limit') is distinct from 'true' then
      return;
    end if;$branch$;
begin
  if position(quota_branch in definition) = 0 or
     position('post_hourly_rate_limited' in definition) = 0 then
    raise exception 'unexpected local publication quota definition';
  end if;
  if __DISABLE__ then
    if position(bypass_branch in definition) = 0 then
      execute replace(definition, quota_branch, bypass_branch);
    end if;
  elsif position(bypass_branch in definition) > 0 then
    execute replace(definition, bypass_branch, quota_branch);
  end if;
end;
$override$;
'@

$disable = if ($Action -eq 'Disable') { 'true' } else { 'false' }
$localHourlyPatch.Replace('__DISABLE__', $disable) |
  docker --context $dockerContext exec -i $localDb psql -X -U postgres -d postgres -v ON_ERROR_STOP=1
if ($LASTEXITCODE -ne 0) { throw 'Could not change the local hourly publication limit.' }
