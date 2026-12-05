# frozen_string_literal: true

# `sig` holds this gem's own signatures, which the gem ships.
target :lib do
  signature "sig"
  check "lib"
  library "json", "yaml", "optparse", "prism", "rbs", "fileutils", "stringio"

  # Steep reports a node it cannot type as UnexpectedError and skips the
  # rest of that node. The default level is hint, so the check would pass.
  configure_code_diagnostics do |hash|
    hash[Steep::Diagnostic::Ruby::UnexpectedError] = :error
  end
end
