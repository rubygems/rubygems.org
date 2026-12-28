- Write the fewest tests that catch distinct, realistic mistakes in behavior
  a change adds or fixes. Refactors and optimizations need no new tests or
  query assertions, and their tests change only to follow renamed or moved
  code. Treat an N+1 fix (queries that grow with record count) as a bug fix.
- For bug fixes, demonstrate that the regression test fails for the original
  bug without the fix and passes with it.
- For security-sensitive changes, exercise the actual security gate with
  relevant allowed and denied cases. For denials, assert both the response
  and absence of unauthorized state changes and unauthorized side effects.
- Check how job changes affect jobs already queued at deploy.
- Benchmark query changes against the latest public database dump.
- `script/load-pg-dump` drops and recreates its target database without
  confirmation. Ensure Rails targets the same database, host,
  and port before running it.
- Create migrations in `db/migrate` with `bin/rails generate migration`,
  and regenerate `db/schema.rb` with `bin/rails db:migrate` against a
  disposable local database.
- For backfills and other updates to existing data, prefer
  `MaintenanceTasks::Task` over migrations or ad hoc scripts; follow
  [Maintenance tasks](doc/maintenance-tasks.md) for design and rollout principles.
- For web-facing strings (views, components, flash messages, mailers), add
  keys to `config/locales/en.yml`, then run `bin/fill-locales`. API-only
  messages, Avo admin strings, and logs should stay plain English.
- For Rails previews, add the hostname to `RAILS_DEVELOPMENT_HOSTS`.
- After workflow or action changes, run `gh actions-lock --no-narrow` and `gh actions-lock --verify`.
- Update the `gh-actions-lock` CLI pin manually; Dependabot only maintains action dependencies.
- Do not add new code comments. Leave existing comments in place unless the
  code they describe changes.
