# db

All SQL lives here; the app calls typed procs. They run SQL with dsql (`libs/dsql`) on `conn`, the UI thread's connection. One file per area: SQL as a local constant, uppercase keywords, one clause per line, explicit columns, read into a struct whose fields match the column names (`AS` where they don't). Name procs noun first: `thread_set_title`, `item_turn_next`.

## Errors

Every proc that touches the database returns `Error` (dsql's) last, an enum with `None` as zero, so `or_return` works. A get with no row is `.No_Rows`; a list with none is empty; `pref_get` is `""` with no error. `.SQL` is SQL the file rejects; `.Scan` is a row that doesn't fit its struct, including NULL in a field that isn't a `Maybe`. Wrong arguments panic. `open` returns `Open_Error`, which adds `.Too_New`. Keep `Error` out of unions, or make the union `#shared_nil`. Tests are in `errors_test.odin`.

## Schema

`schema.sql` is the schema. `schema.odin` has a `*_Row` struct per table, column for column, a `Maybe` for each nullable column; `schema_test.odin` fails when they drift, so change both together.

- No triggers or `ON DELETE CASCADE`. Delete children first, in a transaction (see `thread_delete`).
- Keep foreign keys, `UNIQUE`, `NOT NULL`, primary keys.

## Migrations

To change the schema, edit `schema.sql` and append a step to `migrations` in `migrate.odin`. Never edit a shipped step. `user_version` counts the steps run; each step is one transaction, with foreign keys off and checked before commit. Newer databases are refused.

## Single writer

Only the UI thread uses the database: one connection, no reader connections. Agent workers hand their events to the UI thread, which writes them.
