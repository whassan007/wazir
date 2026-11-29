#!/bin/bash

DRY_RUN=false
if [[ "$1" == "--dry-run" ]]; then
    DRY_RUN=true
fi

# Create groups
for group in wazir-gov wazir-orch wazir-ver; do
    if $DRY_RUN; then
        echo "Would create group: $group"
    else
        if ! getent group "$group" > /dev/null 2>&1; then
            sudo groupadd "$group"
        fi
    fi
done

# Create users
for user in wazir-gov wazir-orch wazir-ver; do
    if $DRY_RUN; then
        echo "Would create user: $user"
    else
        if ! id "$user" > /dev/null 2>&1; then
            sudo useradd -r -g "$user" -s /sbin/nologin "$user"
        fi
    fi
done

# Create directories and set permissions
for dir in gov orch ver; do
    if $DRY_RUN; then
        echo "Would create directory: /etc/wazir/keys/$dir"
        echo "Would set permissions for /etc/wazir/keys/$dir to 700"
        echo "Would set permissions for /etc/wazir/keys/$dir/* to 0600"
    else
        sudo mkdir -p "/etc/wazir/keys/$dir"
        sudo chmod 700 "/etc/wazir/keys/$dir"
        sudo touch "/etc/wazir/keys/$dir/.keep"
        sudo chmod 0600 "/etc/wazir/keys/$dir/.keep"
    fi
done

# Print status
echo "Setup completed."
if $DRY_RUN; then
    echo "(Dry run mode - no changes made)"
fi