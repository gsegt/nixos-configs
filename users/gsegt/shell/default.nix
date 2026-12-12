{ lib, config, ... }:

let
  # Fish-style abbreviations: expanded in place on space or enter when typed as a command
  abbreviations = {
    ls = "ls -l";
    mkdir = "mkdir -vp";
    cp = "cp -v";
    mv = "mv -v";
    rm = "rm -v";
    bye = "sudo systemctl poweroff";
    reboot = "sudo systemctl reboot";
    watch = "watch -n 1";
    nrs = "nixos-rebuild --sudo switch";
    nrb = "nixos-rebuild --sudo boot";
    nfu = "nix flake update";
    sops = "nix shell nixpkgs#sops --command sh -c \"SOPS_AGE_KEY_CMD='sudo tail -n 1 /etc/secrets/sops/age/keys.txt' sops /etc/nixos/secrets/default.yaml\"";
  };
in
{
  programs.zsh = {
    enable = true;
    dotDir = "${config.xdg.configHome}/zsh";
    defaultKeymap = "emacs";

    # The only three plugins, sourced directly without a plugin manager
    autosuggestion.enable = true; # Grey inline suggestions, accepted with → / End / Ctrl+F, one word with Ctrl+→
    syntaxHighlighting.enable = true;
    historySubstringSearch = {
      enable = true; # ↑ / ↓ search history for what is already typed
      searchUpKey = [
        "^[[A"
        "^[OA"
      ];
      searchDownKey = [
        "^[[B"
        "^[OB"
      ];
    };

    # Cache the completion dump outside $HOME
    completionInit = ''
      autoload -U compinit
      [[ -d ''${XDG_CACHE_HOME:-$HOME/.cache}/zsh ]] || mkdir -p ''${XDG_CACHE_HOME:-$HOME/.cache}/zsh
      compinit -d ''${XDG_CACHE_HOME:-$HOME/.cache}/zsh/zcompdump-$ZSH_VERSION
    '';

    history = {
      path = "${config.xdg.stateHome}/zsh/history";
      size = 50000;
      save = 50000;
      ignoreAllDups = true;
      ignoreSpace = true;
      expireDuplicatesFirst = true;
      share = false; # Like fish: commands from other sessions show up in new shells, not live
    };

    setOptions = [
      "AUTO_CD" # Type a directory to cd into it
      "AUTO_PUSHD"
      "PUSHD_IGNORE_DUPS"
      "INC_APPEND_HISTORY" # Save each command as soon as it runs
      "INTERACTIVE_COMMENTS"
      "NO_BEEP"
      "NO_BANG_HIST" # Like fish, ! is literal; !! and !$ are expanded by the widgets below instead
    ];

    initContent = lib.mkMerge [
      (lib.mkOrder 560 ''
        [[ -n $XDG_BIN_HOME ]] && path=($XDG_BIN_HOME $path)
      '')

      # Before zsh-syntax-highlighting (1200), which must load after all widgets are defined
      ''
        # Completion: menu, smart case and fuzzy-ish matching like fish
        zstyle ':completion:*' menu select
        zstyle ':completion:*' matcher-list 'm:{[:lower:]}={[:upper:]}' 'r:|[._-]=* r:|=*' 'l:|=* r:|=*'
        zstyle ':completion:*' list-colors ''${(s.:.)LS_COLORS}
        zstyle ':completion:*' group-name '''
        zstyle ':completion:*:descriptions' format '%F{yellow}%d%f'
        zstyle ':completion:*' use-cache on
        zstyle ':completion:*' cache-path ''${XDG_CACHE_HOME:-$HOME/.cache}/zsh/zcompcache
        bindkey '^[[Z' reverse-menu-complete

        # Keys fish binds that zsh leaves out
        # Home / End depend on the terminal: normal mode, application mode (set by /etc/zinputrc), Linux console
        for seq in '^[[H' '^[OH' '^[[1~'; do bindkey $seq beginning-of-line; done
        for seq in '^[[F' '^[OF' '^[[4~'; do bindkey $seq end-of-line; done
        unset seq
        bindkey '^[[3~' delete-char
        bindkey '^[[1;5C' forward-word
        bindkey '^[[1;5D' backward-word
        bindkey '^[[3;5~' kill-word
        bindkey '^H' backward-kill-word

        # Ctrl+R: fuzzy history search with fzf, without its Ctrl+T and Alt+C widgets
        FZF_CTRL_T_COMMAND= FZF_ALT_C_COMMAND=
        source ${config.programs.fzf.package}/share/fzf/key-bindings.zsh
        unset FZF_CTRL_T_COMMAND FZF_ALT_C_COMMAND
        WORDCHARS=''${WORDCHARS//[\/.-]}

        # Abbreviations
        typeset -gA __abbrs=(
        ${lib.concatStringsSep "\n" (
          lib.mapAttrsToList (
            name: value: "  ${lib.escapeShellArg name} ${lib.escapeShellArg value}"
          ) abbreviations
        )}
        )

        # Expand the word before the cursor if it is in command position
        __abbr_expand() {
          emulate -L zsh -o extended_glob
          local word=''${LBUFFER##*[[:space:]\;\|\&\(]}
          [[ -n $word ]] && (( ''${+__abbrs[$word]} )) || return 0
          local prefix=''${LBUFFER[1,-$(( ''${#word} + 1 ))]}
          [[ $prefix == ([[:space:]]#|*[\;\|\&\(][[:space:]]#) ]] || return 0
          LBUFFER=$prefix''${__abbrs[$word]}
        }
        __abbr_space() { __abbr_expand; zle self-insert }
        __abbr_accept() { __abbr_expand; zle accept-line }
        __abbr_literal_space() { LBUFFER+=' ' }
        zle -N __abbr_space
        zle -N __abbr_accept
        zle -N __abbr_literal_space
        bindkey ' ' __abbr_space
        bindkey '^M' __abbr_accept
        bindkey '^@' __abbr_literal_space # Ctrl+Space inserts a space without expanding, as in fish
        bindkey -M isearch ' ' self-insert

        # !! inserts the previous command, !$ its last argument
        __bang() {
          if [[ ''${LBUFFER##*[[:space:]]} == '!' ]]; then
            LBUFFER=''${LBUFFER%!}''${''${(@v)history}[1]}
          else
            LBUFFER+='!'
          fi
        }
        __dollar() {
          if [[ ''${LBUFFER##*[[:space:]]} == '!' ]]; then
            LBUFFER=''${LBUFFER%!}
            zle insert-last-word
          else
            LBUFFER+='$'
          fi
        }
        zle -N __bang
        zle -N __dollar
        bindkey '!' __bang
        bindkey '$' __dollar
      ''
    ];
  };

  programs.fzf = {
    enable = true;
    enableZshIntegration = false; # Only Ctrl+R is wanted, sourced in the zsh init above
  };

  programs.starship.enable = true;
}
