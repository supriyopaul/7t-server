#!/usr/bin/env bash
# runc wrapper to strip incompatible namespaces and mounts on Android kernels.

set -e

# Log call to temp file
echo "[$(date)] Called with: $@" >> /tmp/runc_calls.log

# Find the bundle directory in arguments
BUNDLE_DIR=""
for ((i=1; i<=$#; i++)); do
    if [ "${!i}" = "--bundle" ] || [ "${!i}" = "-b" ]; then
        next_idx=$((i+1))
        BUNDLE_DIR="${!next_idx}"
        break
    fi
done

# If a bundle directory was found and config.json exists
if [ -n "$BUNDLE_DIR" ] && [ -f "$BUNDLE_DIR/config.json" ]; then
    cp "$BUNDLE_DIR/config.json" /tmp/config.json.last
    /usr/bin/python3 -c "
import json, os
config_path = os.path.join('$BUNDLE_DIR', 'config.json')
if os.path.exists(config_path):
    try:
        with open(config_path, 'r') as f:
            data = json.load(f)
        
        # Filter out mqueue mount
        if 'mounts' in data:
            data['mounts'] = [m for m in data['mounts'] if m.get('type') != 'mqueue']
            
        # Filter out incompatible namespaces (pid, ipc, user)
        if 'linux' in data and 'namespaces' in data['linux']:
            data['linux']['namespaces'] = [ns for ns in data['linux']['namespaces'] if ns.get('type') not in ['pid', 'ipc', 'user']]
            
        # Bypass cgroup BPF devices programming by clearing cgroupsPath and device resources
        if 'linux' in data:
            if 'cgroupsPath' in data['linux']:
                data['linux']['cgroupsPath'] = ''
            if 'resources' in data['linux'] and 'devices' in data['linux']['resources']:
                data['linux']['resources']['devices'] = []
            
        with open(config_path, 'w') as f:
            json.dump(data, f, indent=2)
    except Exception as e:
        with open('/tmp/runc_wrapper_error.log', 'a') as log_f:
            log_f.write(f'Error parsing/modifying OCI spec: {str(e)}\n')
"
fi

# Rebuild arguments to inject --no-pivot for create and run commands
args=()
for arg in "$@"; do
    if [ "$arg" = "create" ]; then
        args+=("create" "--no-pivot")
    elif [ "$arg" = "run" ]; then
        args+=("run" "--no-pivot")
    else
        args+=("$arg")
    fi
done

# Execute the real runc with rootless override and no-pivot to ignore cgroups and pivot_root constraints
exec /usr/bin/runc.real --rootless true "${args[@]}"
