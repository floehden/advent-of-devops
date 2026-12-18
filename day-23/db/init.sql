-- Runs once, when the database volume is empty.
CREATE TABLE jobs (
    id         bigserial PRIMARY KEY,
    text       text        NOT NULL,
    status     text        NOT NULL DEFAULT 'queued',
    result     text,
    api        text,        -- the backend replica that accepted the job
    worker     text,        -- the worker that ran it
    created_at timestamptz NOT NULL DEFAULT now(),
    done_at    timestamptz
);
