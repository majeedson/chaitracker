-- Front-end-only flexible-duty scheduling display. No attendance or payroll logic changes.
CREATE OR REPLACE FUNCTION public.get_app_release() RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $function$ select jsonb_build_object('schema_build',159) $function$;
