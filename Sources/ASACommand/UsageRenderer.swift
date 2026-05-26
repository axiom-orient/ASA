package enum UsageRenderer {
    static func usage(executableName: String) -> String {
        """
        Usage:
          \(executableName) [--api-key] [--auth-path PATH] [--auth-home PATH]
                            [--provider NAME] [--base-url URL] [--issuer URL] [--default-model MODEL]
                            [--default-effort EFFORT] [--client-version VERSION] <command>

        Commands:
          run [--json] [--run-id ID] [--root PATH] [--journal-root PATH] [--effect-root PATH]
              [--model MODEL] [--effort EFFORT]
              [--web] [--search-endpoint URL] [--web-timeout-ms N] [--web-max-bytes N] [--web-search-limit N]
              [--skill-list]
              [--skill-root PATH|--skill-dir PATH] [--command-root PATH|--skill-command-dir PATH] [--skill NAME] [--skill-args TEXT]
              [--skill-max-bytes N] [--skill-max-rendered-bytes N] [--skill-max-lines N]
              [--skill-plugin-root NAME=PATH|DIR] [--skill-plugin NAME=PATH|DIR]
              [--hook-root PATH] [--enable-shell-hooks] [--enable-http-hooks] [--enable-model-hooks]
              [--hook-shell-allow RULE] [--hook-timeout-ms N] [--hook-max-output-bytes N]
              --text TEXT
          send <prompt> [--model MODEL] [--effort EFFORT]
          models list
          auth status
          auth refresh
          provider-status [--json]

        Provider rules:
          no --provider flag => chatgpt or openai inferred from auth/api-key flags
          --provider chatgpt|openai|apixy|deterministic
          --api-key => OpenAI API transport using auth.json OPENAI_API_KEY/api_key
          default auth source => CODEX_HOME/auth.json or macOS ~/.codex/auth.json
        """
    }

    static let runUsage = """
    usage: asa [global provider options] run [--json] [--run-id ID] [--root PATH] [--journal-root PATH] [--effect-root PATH]
               [--model MODEL] [--effort EFFORT]
               [--web] [--search-endpoint URL] [--web-timeout-ms N] [--web-max-bytes N] [--web-search-limit N]
               [--skill-list]
               [--skill-root PATH|--skill-dir PATH] [--command-root PATH|--skill-command-dir PATH] [--skill NAME] [--skill-args TEXT]
               [--skill-max-bytes N] [--skill-max-rendered-bytes N] [--skill-max-lines N]
               [--skill-plugin-root NAME=PATH|DIR] [--skill-plugin NAME=PATH|DIR]
               [--hook-root PATH] [--enable-shell-hooks] [--enable-http-hooks] [--enable-model-hooks]
               [--hook-shell-allow RULE] [--hook-timeout-ms N] [--hook-max-output-bytes N]
               --text TEXT
    """
}
