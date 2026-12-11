-- Exact DEV operator-only pre-provision, no credential in Git. Run only with separate
-- migration/provider authority after checking the project identity.
CREATE ROLE scc_notification_worker NOLOGIN NOINHERIT NOBYPASSRLS NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION;
-- M13 grants only three execution functions. Activate LOGIN with rotated secret through
-- the approved provider procedure, only after ACL verification; no role memberships.
