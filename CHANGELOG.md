# Changelog

## [Unreleased]

- The gem needs Ruby 3.4 or later. Ruby 3.3 is no longer supported.
- Local OpenAPI references can traverse arrays and empty object keys. A reference inside a component uses the nested schema, even if another component has the same name as the last path segment. Invalid array indexes and recursive inline references fail before replacing the contract.
- The signatures for operations now describe the operation ID, HTTP verb, path template, parameters and source object.

- Inline maps with typed `additionalProperties` keep their lookup types on a model, including when the map itself is optional. The signatures for contract generation also specify the return types of the name converters and type helpers.
- Named maps with typed `additionalProperties` now have a string lookup on their interface. Conform checks the entries when the model exposes a hash.
- Keys and enum strings containing Ruby interpolation markers such as `#{id}` keep their exact spelling when the RBS is read back.
- The RBS command reports empty enums and enum values without RBS literals before replacing the contract.
- OpenAPI schemas with `type: "null"` or `enum: [null]` now generate `nil` for both records and interfaces. A required null field must still appear in the JSON.
- Conform checks map keys as well as values. It quotes path members such as `["sku.a"]` to distinguish one key from nested fields.
- The gem's RBS manifest loads the signatures it references from `rbs`, `logger`, `prism`, `stringio`.

- The signatures of `SchemaSplint::CLI.run`, `.rbs`, and `.conform` take `IO | StringIO` for `out:` and `err:`, so a caller that captures the output passes Steep. `out:` was `untyped` and `err:` was `IO`.
- `SchemaSplint::Spec#operation` raises `SchemaSplint::Error` for an id the document does not have, and its signature returns `Operation`. It returned nil.

## [0.2.0] - 2026-12-10

- `SchemaSplint::Conform` holds an object to an interface, such as a model that answers through `method_missing`: it calls every reader and `[]` with every key, follows nested objects, and reports a wrong value or a call that raises at its path (`$.payment.amount`, `$["payment"]["amount"]`). It used to stop with "does not check ... yet".
- `SchemaSplint::Conform#answers(object, interface)` says how the object answers each reader of the interface: `:def`, `:method_missing`, or `:nothing`.

## [0.1.0] - 2026-12-06

First release. schema_splint lays an OpenAPI document over existing Ruby code as RBS, and writes no Ruby.

- `schema-splint rbs --spec OPENAPI --module NAME --out FILE` writes, for each schema, an interface with a snake_case reader per field and one `[]` overload per key (as a string or a symbol), and a record with the wire's string keys. Each 2xx JSON body of an operation gets an alias such as `get_order_200`. `--check` writes nothing and fails when the file is stale.
- Optional keys are `?`, nullable values are `T?`, enums are literal unions, and formats stay `String`.
- `SchemaSplint::Conform#problems` and `#check!` hold a value to the same RBS at runtime and report each break with its JSON path. String keys, symbol keys, and `with_indifferent_access` hashes are read, and keys the type does not name are ignored. `schema-splint conform --sig DIR --type NAME JSON_FILE...` does the same from the command line.
- Ruby 3.3 or later.
