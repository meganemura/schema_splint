# Changelog

## [0.1.0] - 2026-12-06

First release. schema_splint lays an OpenAPI document over existing Ruby code as RBS, and writes no Ruby.

- `schema-splint rbs --spec OPENAPI --module NAME --out FILE` writes, for each schema, an interface with a snake_case reader per field and one `[]` overload per key (as a string or a symbol), and a record with the wire's string keys. Each 2xx JSON body of an operation gets an alias such as `get_order_200`. `--check` writes nothing and fails when the file is stale.
- Optional keys are `?`, nullable values are `T?`, enums are literal unions, and formats stay `String`.
- `SchemaSplint::Conform#problems` and `#check!` hold a value to the same RBS at runtime and report each break with its JSON path. String keys, symbol keys, and `with_indifferent_access` hashes are read, and keys the type does not name are ignored. `schema-splint conform --sig DIR --type NAME JSON_FILE...` does the same from the command line.
- Ruby 3.3 or later.
