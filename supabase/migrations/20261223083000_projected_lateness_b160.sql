-- Front-end-only projected shortfall indicator; no attendance or payroll calculation changes.
CREATE OR REPLACE FUNCTION public.get_app_release() RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $function$ select jsonb_build_object('schema_build',160) $function$;
