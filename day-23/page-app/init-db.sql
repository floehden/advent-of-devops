-- Scaffolding: the page mounts ./init-db.sql into the database.
CREATE TABLE IF NOT EXISTS items (id serial PRIMARY KEY, name text NOT NULL);
