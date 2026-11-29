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

# Create directories, generate Ed25519 keys, and set owner-only permissions
for dir in gov orch ver; do
    owner="wazir-$dir"
    if $DRY_RUN; then
        echo "Would create directory: /etc/wazir/keys/$dir (owner $owner, mode 700)"
        echo "Would generate Ed25519 key: /etc/wazir/keys/$dir/ed25519.key (owner $owner, mode 0600)"
    else
        sudo mkdir -p "/etc/wazir/keys/$dir"
        sudo chown "$owner:$owner" "/etc/wazir/keys/$dir"
        sudo chmod 700 "/etc/wazir/keys/$dir"
        if [[ ! -f "/etc/wazir/keys/$dir/ed25519.key" ]]; then
            sudo openssl genpkey -algorithm ED25519 -out "/etc/wazir/keys/$dir/ed25519.key"
        fi
        sudo chown "$owner:$owner" "/etc/wazir/keys/$dir/ed25519.key"
        sudo chmod 0600 "/etc/wazir/keys/$dir/ed25519.key"
    fi
done

# Print status
echo "Setup completed."
if $DRY_RUN; then
    echo "(Dry run mode - no changes made)"
fi