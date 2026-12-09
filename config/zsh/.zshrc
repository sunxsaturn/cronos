# cronos interactive Zsh configuration.
# Timestamped, de-duplicated history is stored beneath the user's state directory.
HISTFILE="${XDG_STATE_HOME:-$HOME/.local/state}/zsh/history"
HISTSIZE=50000
SAVEHIST=50000
mkdir -p -- "${HISTFILE:h}"

setopt EXTENDED_HISTORY
setopt HIST_IGNORE_ALL_DUPS
setopt HIST_SAVE_NO_DUPS
setopt HIST_EXPIRE_DUPS_FIRST
setopt HIST_REDUCE_BLANKS
setopt HIST_IGNORE_SPACE
setopt INC_APPEND_HISTORY
setopt SHARE_HISTORY
setopt HIST_VERIFY
setopt CORRECT
unsetopt BEEP

# Safe, non-destructive convenience aliases.
alias ll='ls -lah --group-directories-first'
alias la='ls -A --group-directories-first'
alias l='ls -CF'
alias ..='cd ..'
alias ...='cd ../..'

# Completion: case-insensitive matching and a selectable menu.
if [[ -d /usr/share/zsh/site-functions ]]; then
  fpath=(/usr/share/zsh/site-functions $fpath)
fi
autoload -Uz compinit
mkdir -p -- "${XDG_CACHE_HOME:-$HOME/.cache}/zsh"
compinit -d "${XDG_CACHE_HOME:-$HOME/.cache}/zsh/zcompdump-${ZSH_VERSION}"
zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list 'm:{a-z}={A-Za-z}'
zstyle ':completion:*' rehash true

bindkey -e
if [[ -r /usr/share/fzf/key-bindings.zsh ]]; then
  source /usr/share/fzf/key-bindings.zsh
fi
if [[ -r /usr/share/fzf/completion.zsh ]]; then
  source /usr/share/fzf/completion.zsh
fi

# Suggestions load before Starship; syntax highlighting must be last.
if [[ -r /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh ]]; then
  source /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh
fi
if command -v starship >/dev/null 2>&1; then
  eval "$(starship init zsh)"
fi

# Fastfetch appears in each interactive Kitty shell, not in scripts.
if [[ -o interactive && -t 1 && "${TERM:-}" == "xterm-kitty" ]] && command -v fastfetch >/dev/null 2>&1; then
  fastfetch
fi

# Keep syntax highlighting last so it wraps all previously loaded widgets.
if [[ -r /usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ]]; then
  source /usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
fi
