# Kovan startup file for bash, passed with `bash --rcfile`.
#
# bash ignores --rcfile in a login shell, so Kovan starts bash as a plain interactive shell and sets
# KOVAN_BASH_LOGIN when the session is meant to be a login shell. This file then does what bash itself would
# have done: /etc/profile and the first of ~/.bash_profile, ~/.bash_login, ~/.profile for a login shell,
# ~/.bashrc otherwise. Kovan's integration script is sourced last. No user file is modified.

if [[ -n ${KOVAN_BASH_LOGIN-} ]]; then
    unset KOVAN_BASH_LOGIN
    [[ -r /etc/profile ]] && builtin source /etc/profile
    for __kovan_profile in "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.profile"; do
        if [[ -r $__kovan_profile ]]; then
            builtin source "$__kovan_profile"
            break
        fi
    done
    unset __kovan_profile
else
    [[ -r $HOME/.bashrc ]] && builtin source "$HOME/.bashrc"
fi

__kovan_script=${BASH_SOURCE[0]%/*}/kovan.bash
[[ -r $__kovan_script ]] && builtin source "$__kovan_script"
unset __kovan_script
