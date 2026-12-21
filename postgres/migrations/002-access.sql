BEGIN;
CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE IF NOT EXISTS accounts (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    login text NOT NULL UNIQUE,
    password_hash text NOT NULL,
    role text NOT NULL CHECK (role IN ('student', 'teacher', 'admin'))
);
CREATE TABLE IF NOT EXISTS sessions (
    token_hash bytea PRIMARY KEY,
    account_id bigint NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    expires_at timestamptz NOT NULL DEFAULT now() + interval '8 hours'
);
CREATE INDEX IF NOT EXISTS session_account ON sessions(account_id);
ALTER TABLE attempts ADD COLUMN IF NOT EXISTS owner_id bigint REFERENCES accounts(id);
ALTER TABLE attempts ADD COLUMN IF NOT EXISTS submitted_at timestamptz;
ALTER TABLE attempts ADD COLUMN IF NOT EXISTS graded_at timestamptz;
GRANT SELECT, INSERT, UPDATE ON accounts TO mini_test_app;
GRANT SELECT, INSERT, DELETE ON sessions TO mini_test_app;
GRANT SELECT, UPDATE ON attempts TO mini_test_app;

-- Existing anonymous attempts stay available only to the administrator.
\getenv admin_password QUIZ_ADMIN_PASSWORD
\getenv teacher_password QUIZ_TEACHER_PASSWORD
\getenv student_password QUIZ_STUDENT_PASSWORD
INSERT INTO accounts(login, password_hash, role)
VALUES ('admin', crypt(:'admin_password', gen_salt('bf', 11)), 'admin'),
       ('teacher', crypt(:'teacher_password', gen_salt('bf', 11)), 'teacher'),
       ('student', crypt(:'student_password', gen_salt('bf', 11)), 'student')
ON CONFLICT (login) DO NOTHING;

-- All API processes read the same revision, including after a Redis outage.
CREATE TABLE IF NOT EXISTS quiz_revision (
    singleton boolean PRIMARY KEY CHECK (singleton),
    version uuid NOT NULL DEFAULT gen_random_uuid()
);
INSERT INTO quiz_revision(singleton) VALUES (true) ON CONFLICT DO NOTHING;
GRANT SELECT, UPDATE ON quiz_revision TO mini_test_app;
CREATE OR REPLACE FUNCTION bump_quiz_revision() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    UPDATE quiz_revision SET version=gen_random_uuid();
    RETURN NULL;
END;
$$;
CREATE OR REPLACE TRIGGER question_change AFTER INSERT OR UPDATE OR DELETE ON questions
    FOR EACH STATEMENT EXECUTE FUNCTION bump_quiz_revision();
COMMIT;

\getenv monitor_password QUIZ_MONITOR_PASSWORD
SELECT format('CREATE ROLE quiz_monitor LOGIN PASSWORD %L', :'monitor_password')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='quiz_monitor')
\gexec
GRANT pg_monitor TO quiz_monitor;
