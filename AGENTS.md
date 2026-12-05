# AGENTS.md

Context for agents that work in this repository.

## What this is

schema_splint lays an OpenAPI document over existing Ruby code as RBS. It writes no Ruby.
`schema-splint rbs` writes each schema as an interface (a reader per field and a `[]` overload per key) and as a record with the wire's string keys. Steep then holds the code to the spec, and `SchemaSplint::Conform` holds data to the same RBS at runtime.
The code it is laid over stays as it is: a model that answers any name through `method_missing` over a `with_indifferent_access` hash needs no change, only one line of RBS that says what the client returns.

## Layout

- `lib/schema_splint/spec.rb` reads an OpenAPI document: schemas, operations, and local `$ref`s.
- `lib/schema_splint/contract.rb` writes the spec as RBS.
- `lib/schema_splint/conform.rb` checks a value against a type in RBS files and reports each break with its JSON path.
- `lib/schema_splint/cli.rb` is the `schema-splint` command.
- `test/fixtures/shop/openapi.yaml` is an invented shop service. `test/overlay_test.rb` lays the contract over an unchanged `method_missing` model and checks the exact errors Steep reports.

## Visibility

This repository is public.
Write all committed text in English: code, comments, docs, commit messages.
`README.ja.md` is the one Japanese file. It follows `README.md` in the same commit, in natural Japanese, one sentence per line, with no em dash.
Do not reference private tools, private repositories, or internal working documents in committed content. Examples and fixtures use invented services, never a real company's API.

## Rules

- The one runtime dependency is `rbs`. The Gemfile pins the development versions exactly. Add a dependency only with the owner's approval, pinned exactly, at least 7 days past its release.
- schema_splint never writes Ruby. What it adds to a project is RBS.
- A change to `lib/` keeps `bundle exec steep check` green and regenerates `sig/generated/` in the same commit. Write `#:` and `# @rbs` types on methods and constants. `lib/schema_splint/version.rb` carries none, because a change to it starts a release; its type is in `sig/version.rbs`.
- Tests run Steep on the RBS the tool writes and assert the exact errors. Write property tests with hegeltest wherever a property exists.
- Comments say why: the constraint, or the alternative that was refused. Each file starts with its responsibility.
- A release or a change of the repository's visibility is the owner's to run. A commit that changes `lib/schema_splint/version.rb` and lands on `main` starts `.github/workflows/release.yml`; `docs/releasing.md` has the steps. Every change that a gem user can notice adds a line under `## [Unreleased]` in `CHANGELOG.md`.

## Commands

- `bundle exec bin/test` runs every test. `bundle exec bin/test test/contract_test.rb` runs one file.
- `bundle exec rbs-inline --output=sig/generated lib` writes `sig/generated/` from the comments in `lib/`.
- `bundle exec steep check` checks `lib/` against `sig/`.
- `bundle exec exe/schema-splint rbs --spec test/fixtures/shop/openapi.yaml --module Shop::Contract --out /tmp/shop.rbs` runs the command from the checkout.
