-- Optional scoped DEV runtime grant. Do not apply as a shared migration.
-- Enable only after separately authorized exact-source delivery and local/DEV verification.
BEGIN;
GRANT EXECUTE ON FUNCTION scc.b09_personal_drive_invitation_action(
 uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,timestamptz,uuid) TO scc_app_login;
COMMIT;
