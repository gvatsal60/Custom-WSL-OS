#!/bin/bash

##########################################################################################
# File: alpine-util.sh
# Author: Vatsal Gupta (gvatsal60)
# Description:
# This script contains utility functions and common operations for managing
# an Alpine-based system. It includes functions for system maintenance,
# package management, and configuration tasks. The script is designed to
# simplify and automate common administrative tasks, ensuring a consistent
# setup across multiple Alpine-based environments.
##########################################################################################

##########################################################################################
# License
##########################################################################################
# This script is licensed under the Apache 2.0 License.

##########################################################################################
# Constants
##########################################################################################
# Exit the script immediately if any command fails
set -e

# Set default username if not provided as an argument
USERNAME=${1:-"root"}
USER_UID=${2:-"root"}
USER_GID=${3:-"root"}

# .bashrc snippet
rc_snippet="$(
    cat <<'EOF'

# Add bin path
if [[ "${PATH}" != *"$HOME/.local/bin"* ]]; then
    export PATH="${PATH}:$HOME/.local/bin";
fi

# Define colors
COLOR_USR='\[\033[01;32m\]'  # User color
COLOR_DIR='\[\033[01;34m\]'  # Directory color
COLOR_GIT='\[\033[01;36m\]'  # Git branch color
COLOR_DEF='\[\033[00m\]'     # Default color
NEWLINE='\n'                 # Newline character

# Function to parse git branch (if available)
parse_git_branch() {
    git branch 2>/dev/null | grep \* | awk '{print " (" $2 ") "}'
}

# Set the PS1 prompt
PS1="${COLOR_USR}\u@\h ${COLOR_DIR}\w ${COLOR_GIT}\$(parse_git_branch)${COLOR_DEF}${NEWLINE}\$ "

# Personal Aliases
alias sou='source ~/.bashrc'

# Add 'update' as an alias in 'bash_history'
echo -e 'update' >> ~/.bash_history

EOF
)"

# WSL Configuration
readonly WSL_CONF_PATH="/etc/wsl.conf"

WSL_CONF="$(
    cat <<EOF

# Set whether WSL supports interop processes like launching Windows apps and adding path variables.
# Setting these to false will block the launch of Windows processes and block adding 'PATH' environment variables.
[interop]
enabled = true
appendWindowsPath = true

# Set the user when launching a distribution with WSL.
[user]
default = ${USERNAME}

# Set a command to run when a new WSL instance launches.
[boot]
command = service docker start

EOF
)"

##########################################################################################
# Functions
##########################################################################################
# Function: println
# Description: Prints a message to the console, followed by a newline.
println() {
    printf "%s\n" "$*" 2>/dev/null
}

# Function: print_err
# Description: Prints an error message to the console, followed by a newline.
print_err() {
    printf "%s\n" "$*" >&2
}

##########################################################################################
# Main Script
##########################################################################################

# Check if the script is running as root
if [ "$(id -u)" -ne 0 ]; then
    print_err "==> Script must be run as root. Use sudo, su, or add \"USER root\" to your Dockerfile before running this script."
    exit 1
fi

# Ensure that login shells get the correct path if the user updated the PATH using ENV.
rm -f /etc/profile.d/00-restore-env.sh
echo "export PATH=${PATH//$(sh -lc 'echo $PATH')/\$PATH}" >/etc/profile.d/00-restore-env.sh
chmod +x /etc/profile.d/00-restore-env.sh

# Upgrade installed packages.
apk upgrade --no-cache

# Create or update a non-root user to match UID/GID.
group_name="${USERNAME}"

# Check if the user exists
if id -u "${USERNAME}" >/dev/null 2>&1; then
    # User exists, update if needed
    current_gid=$(id -g "${USERNAME}")
    current_uid=$(id -u "${USERNAME}")

    if [ -n "${USER_GID}" ] && [ "${USER_GID}" -ne "${current_gid}" ]; then
        group_name="$(id -gn "${USERNAME}")"
        sed -i "s/:${current_gid}:$/:${USER_GID}:/" /etc/group
        sed -i "s/:${current_gid}:$/:${USER_GID}:/" /etc/passwd
    fi

    if [ -n "${USER_UID}" ] && [ "${USER_UID}" -ne "${current_uid}" ]; then
        sed -i "s/^${USERNAME}:x:${current_uid}:/${USERNAME}:x:${USER_UID}:/" /etc/passwd
    fi
else
    # Create user
    if [ -n "${USER_GID}" ]; then
        addgroup -g "${USER_GID}" "${USERNAME}"
    else
        addgroup "${USERNAME}"
    fi

    if [ -n "${USER_UID}" ]; then
        adduser -s /bin/bash -u "${USER_UID}" -G "${USERNAME}" -D "${USERNAME}"
    else
        adduser -s /bin/bash -G "${USERNAME}" -D "${USERNAME}"
    fi
fi

# Add sudo support for non-root user
if [ "${USERNAME}" != "root" ]; then
    echo "${USERNAME} ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/${USERNAME}"
    chmod 0440 "/etc/sudoers.d/${USERNAME}"
fi

# Add ${USER} to 'docker' group if the group exists
if getent group docker >/dev/null; then
    addgroup "${USERNAME}" docker
fi

# Copy the WSL configuration into place
if [ -f "${WSL_CONF_PATH}" ]; then
    println "==> ${WSL_CONF_PATH} already exists; skipping."
else
    println "==> Writing ${WSL_CONF_PATH}"
    printf '%s\n' "${WSL_CONF}" > "${WSL_CONF_PATH}"
fi

# Shell customization section
if [ "${USERNAME}" = "root" ]; then
    user_rc_path="/root"
else
    user_rc_path="/home/${USERNAME}"
fi

# Restore user .bashrc defaults from skeleton file if it doesn't exist or is empty
if [ ! -f "${user_rc_path}/.bashrc" ] || [ ! -s "${user_rc_path}/.bashrc" ]; then
    cp /etc/skel/.bashrc "${user_rc_path}/.bashrc"
fi

# Add RC snippet and custom bash prompt
if id "${USERNAME}" &>/dev/null; then
    printf '%s\n' "${rc_snippet}" >> "${user_rc_path}/.bashrc"
    printf '%s\n' 'export PROMPT_DIRTRIM=4' >> "${user_rc_path}/.bashrc"
    chown "${USERNAME}":"${group_name}" "${user_rc_path}/.bashrc"
else
    printf '%s\n' "${rc_snippet}" >> /etc/bash/bashrc
fi

# Configure WSL Startup Script
printf '%s\n' "${WSL_CONF}" > "${WSL_CONF_PATH}"

println "==> Alpine setup complete."
