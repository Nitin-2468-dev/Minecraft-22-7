#!/bin/bash
set -euo pipefail

# =============================
# Enhanced Multi-VM Manager with Auto-Login
# =============================

# Function to display header
display_header() {
    clear
    cat << "EOF"
========================================================================
  _    _  ____  _____ _____ _   _  _____ ____   ______     ________
 | |  | |/ __ \|  __ \_   _| \ | |/ ____|  _ \ / __ \ \   / /___  /
 | |__| | |  | | |__) || | |  \| | |  __| |_) | |  | \ \_/ /   / / 
 |  __  | |  | |  ___/ | | |   \ | | |_ |  _ <| |  | |\   /   / /  
 | |  | | |__| | |    _| |_| |\  | |__| | |_) | |__| | | |   / /__ 
 |_|  |_|\____/|_|   |_____|_| \_|\_____|____/ \____/  |_|  /_____|
                                                                  
                    POWERED BY HOPINGBOYZ
========================================================================
EOF
    echo
}

# Function to display colored output
print_status() {
    local type=$1
    local message=$2
    
    case $type in
        "INFO") echo -e "\033[1;34m[INFO]\033[0m $message" ;;
        "WARN") echo -e "\033[1;33m[WARN]\033[0m $message" ;;
        "ERROR") echo -e "\033[1;31m[ERROR]\033[0m $message" ;;
        "SUCCESS") echo -e "\033[1;32m[SUCCESS]\033[0m $message" ;;
        "INPUT") echo -e "\033[1;36m[INPUT]\033[0m $message" ;;
        *) echo "[$type] $message" ;;
    esac
}

# Function to validate input
validate_input() {
    local type=$1
    local value=$2
    
    case $type in
        "number")
            if ! [[ "$value" =~ ^[0-9]+$ ]]; then
                print_status "ERROR" "Must be a number"
                return 1
            fi
            ;;
        "size")
            if ! [[ "$value" =~ ^[0-9]+[GgMm]$ ]]; then
                print_status "ERROR" "Must be a size with unit (e.g., 100G, 512M)"
                return 1
            fi
            ;;
        "port")
            if ! [[ "$value" =~ ^[0-9]+$ ]] || [ "$value" -lt 23 ] || [ "$value" -gt 65535 ]; then
                print_status "ERROR" "Must be a valid port number (23-65535)"
                return 1
            fi
            ;;
        "name")
            if ! [[ "$value" =~ ^[a-zA-Z0-9_-]+$ ]]; then
                print_status "ERROR" "VM name can only contain letters, numbers, hyphens, and underscores"
                return 1
            fi
            ;;
        "username")
            if ! [[ "$value" =~ ^[a-z_][a-z0-9_-]*$ ]]; then
                print_status "ERROR" "Username must start with a letter or underscore, and contain only letters, numbers, hyphens, and underscores"
                return 1
            fi
            ;;
    esac
    return 0
}

# Function to check dependencies
check_dependencies() {
    local deps=("qemu-system-x86_64" "wget" "cloud-localds" "qemu-img")
    local missing_deps=()
    
    for dep in "${deps[@]}"; do
        if ! command -v "$dep" &> /dev/null; then
            missing_deps+=("$dep")
        fi
    done
    
    if [ ${#missing_deps[@]} -ne 0 ]; then
        print_status "ERROR" "Missing dependencies: ${missing_deps[*]}"
        print_status "INFO" "On Ubuntu/Debian, try: sudo apt install qemu-system cloud-image-utils wget"
        exit 1
    fi
}

# Function to cleanup temporary files
cleanup() {
    if [ -f "user-data" ]; then rm -f "user-data"; fi
    if [ -f "meta-data" ]; then rm -f "meta-data"; fi
}

# Function to get all VM configurations
get_vm_list() {
    find "$VM_DIR" -name "*.conf" -exec basename {} .conf \; 2>/dev/null | sort
}

# Function to load VM configuration
load_vm_config() {
    local vm_name=$1
    local config_file="$VM_DIR/$vm_name.conf"
    
    if [[ -f "$config_file" ]]; then
        # Clear previous variables
        unset VM_NAME OS_TYPE CODENAME IMG_URL HOSTNAME USERNAME PASSWORD
        unset DISK_SIZE MEMORY CPUS SSH_PORT GUI_MODE PORT_FORWARDS IMG_FILE SEED_FILE CREATED AUTO_LOGIN AUTO_START STARTUP_COMMAND
        
        source "$config_file"
        # Set defaults for new variables if not present in config
        AUTO_LOGIN="${AUTO_LOGIN:-true}"
        AUTO_START="${AUTO_START:-false}"
        STARTUP_COMMAND="${STARTUP_COMMAND:-}"
        return 0
    else
        print_status "ERROR" "Configuration for VM '$vm_name' not found"
        return 1
    fi
}

# Function to save VM configuration
save_vm_config() {
    local config_file="$VM_DIR/$VM_NAME.conf"
    
    cat > "$config_file" <<EOF
VM_NAME="$VM_NAME"
OS_TYPE="$OS_TYPE"
CODENAME="$CODENAME"
IMG_URL="$IMG_URL"
HOSTNAME="$HOSTNAME"
USERNAME="$USERNAME"
PASSWORD="$PASSWORD"
DISK_SIZE="$DISK_SIZE"
MEMORY="$MEMORY"
CPUS="$CPUS"
SSH_PORT="$SSH_PORT"
GUI_MODE="$GUI_MODE"
AUTO_LOGIN="$AUTO_LOGIN"
AUTO_START="$AUTO_START"
STARTUP_COMMAND="$STARTUP_COMMAND"
PORT_FORWARDS="$PORT_FORWARDS"
IMG_FILE="$IMG_FILE"
SEED_FILE="$SEED_FILE"
CREATED="$CREATED"
EOF
    
    print_status "SUCCESS" "Configuration saved to $config_file"
}

# Function to create new VM
create_new_vm() {
    print_status "INFO" "Creating a new VM"
    
    # OS Selection
    print_status "INFO" "Select an OS to set up:"
    local os_options=()
    local i=1
    for os in "${!OS_OPTIONS[@]}"; do
        echo "  $i) $os"
        os_options[$i]="$os"
        ((i++))
    done
    
    while true; do
        read -p "$(print_status "INPUT" "Enter your choice (1-${#OS_OPTIONS[@]}): ")" choice
        if [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le ${#OS_OPTIONS[@]} ]; then
            local os="${os_options[$choice]}"
            IFS='|' read -r OS_TYPE CODENAME IMG_URL DEFAULT_HOSTNAME DEFAULT_USERNAME DEFAULT_PASSWORD <<< "${OS_OPTIONS[$os]}"
            break
        else
            print_status "ERROR" "Invalid selection. Try again."
        fi
    done

    # Custom Inputs with validation
    while true; do
        read -p "$(print_status "INPUT" "Enter VM name (default: $DEFAULT_HOSTNAME): ")" VM_NAME
        VM_NAME="${VM_NAME:-$DEFAULT_HOSTNAME}"
        if validate_input "name" "$VM_NAME"; then
            # Check if VM name already exists
            if [[ -f "$VM_DIR/$VM_NAME.conf" ]]; then
                print_status "ERROR" "VM with name '$VM_NAME' already exists"
            else
                break
            fi
        fi
    done

    while true; do
        read -p "$(print_status "INPUT" "Enter hostname (default: $VM_NAME): ")" HOSTNAME
        HOSTNAME="${HOSTNAME:-$VM_NAME}"
        if validate_input "name" "$HOSTNAME"; then
            break
        fi
    done

    # Force root credentials
    USERNAME="root"
    PASSWORD="root"
    print_status "INFO" "Using default credentials: username=root, password=root"

    while true; do
        read -p "$(print_status "INPUT" "Disk size (default: 20G): ")" DISK_SIZE
        DISK_SIZE="${DISK_SIZE:-20G}"
        if validate_input "size" "$DISK_SIZE"; then
            break
        fi
    done

    while true; do
        read -p "$(print_status "INPUT" "Memory in MB (default: 2048): ")" MEMORY
        MEMORY="${MEMORY:-2048}"
        if validate_input "number" "$MEMORY"; then
            break
        fi
    done

    while true; do
        read -p "$(print_status "INPUT" "Number of CPUs (default: 2): ")" CPUS
        CPUS="${CPUS:-2}"
        if validate_input "number" "$CPUS"; then
            break
        fi
    done

    while true; do
        read -p "$(print_status "INPUT" "SSH Port (default: 2222): ")" SSH_PORT
        SSH_PORT="${SSH_PORT:-2222}"
        if validate_input "port" "$SSH_PORT"; then
            # Check if port is already in use
            if ss -tln 2>/dev/null | grep -q ":$SSH_PORT "; then
                print_status "ERROR" "Port $SSH_PORT is already in use"
            else
                break
            fi
        fi
    done

    while true; do
        read -p "$(print_status "INPUT" "Enable GUI mode? (y/n, default: n): ")" gui_input
        GUI_MODE=false
        gui_input="${gui_input:-n}"
        if [[ "$gui_input" =~ ^[Yy]$ ]]; then 
            GUI_MODE=true
            break
        elif [[ "$gui_input" =~ ^[Nn]$ ]]; then
            break
        else
            print_status "ERROR" "Please answer y or n"
        fi
    done

    # Auto-login console option
    while true; do
        read -p "$(print_status "INPUT" "Enable auto-login console? (y/n, default: y): ")" autologin_input
        AUTO_LOGIN=true
        autologin_input="${autologin_input:-y}"
        if [[ "$autologin_input" =~ ^[Yy]$ ]]; then 
            AUTO_LOGIN=true
            break
        elif [[ "$autologin_input" =~ ^[Nn]$ ]]; then
            AUTO_LOGIN=false
            break
        else
            print_status "ERROR" "Please answer y or n"
        fi
    done

    # Auto-start option
    while true; do
        read -p "$(print_status "INPUT" "Set as auto-start VM? (y/n, default: n): ")" autostart_input
        AUTO_START=false
        autostart_input="${autostart_input:-n}"
        if [[ "$autostart_input" =~ ^[Yy]$ ]]; then 
            AUTO_START=true
            break
        elif [[ "$autostart_input" =~ ^[Nn]$ ]]; then
            AUTO_START=false
            break
        else
            print_status "ERROR" "Please answer y or n"
        fi
    done

    # Startup command option
    STARTUP_COMMAND=""
    if [[ "$AUTO_START" == true ]]; then
        read -p "$(print_status "INPUT" "Enter startup command to run automatically (press Enter for none): ")" STARTUP_COMMAND
        if [[ -n "$STARTUP_COMMAND" ]]; then
            print_status "INFO" "Startup command set: $STARTUP_COMMAND"
        fi
    fi

    # Additional network options
    read -p "$(print_status "INPUT" "Additional port forwards (e.g., 8080:80, press Enter for none): ")" PORT_FORWARDS

    IMG_FILE="$VM_DIR/$VM_NAME.img"
    SEED_FILE="$VM_DIR/$VM_NAME-seed.iso"
    CREATED="$(date)"

    # Download and setup VM image
    setup_vm_image
    
    # Save configuration
    save_vm_config
}

# Function to setup VM image
setup_vm_image() {
    print_status "INFO" "Downloading and preparing image..."
    
    # Create VM directory if it doesn't exist
    mkdir -p "$VM_DIR"
    
    # Check if image already exists
    if [[ -f "$IMG_FILE" ]]; then
        print_status "INFO" "Image file already exists. Skipping download."
    else
        print_status "INFO" "Downloading image from $IMG_URL..."
        if ! wget --progress=bar:force "$IMG_URL" -O "$IMG_FILE.tmp"; then
            print_status "ERROR" "Failed to download image from $IMG_URL"
            exit 1
        fi
        mv "$IMG_FILE.tmp" "$IMG_FILE"
    fi
    
    # Resize the disk image if needed
    if ! qemu-img resize "$IMG_FILE" "$DISK_SIZE" 2>/dev/null; then
        print_status "WARN" "Failed to resize disk image. Creating new image with specified size..."
        # Create a new image with the specified size
        rm -f "$IMG_FILE"
        qemu-img create -f qcow2 -F qcow2 -b "$IMG_FILE" "$IMG_FILE.tmp" "$DISK_SIZE" 2>/dev/null || \
        qemu-img create -f qcow2 "$IMG_FILE" "$DISK_SIZE"
        if [ -f "$IMG_FILE.tmp" ]; then
            mv "$IMG_FILE.tmp" "$IMG_FILE"
        fi
    fi

    # Create cloud-init seed with root/root credentials
    create_cloud_init_seed
    
    if [[ "${AUTO_LOGIN:-true}" == true ]]; then
        print_status "SUCCESS" "VM '$VM_NAME' created successfully with root/root credentials and auto-login console."
    else
        print_status "SUCCESS" "VM '$VM_NAME' created successfully with root/root credentials."
    fi
}

# Function to create cloud-init seed ISO
create_cloud_init_seed() {
    local tmpd
    tmpd="$(mktemp -d)" || { print_status "ERROR" "mktemp failed"; return 1; }

    # Generate unique instance-id to force cloud-init to run on each boot
    local iid
    if date +%s%3N >/dev/null 2>&1; then
        iid="$(date +%s%3N)"
    else
        iid="$(date +%s)"
    fi

    # Create user-data with root/root credentials, SSH configuration, and optional auto-login
    cat >"$tmpd/user-data" <<EOF
#cloud-config
hostname: $HOSTNAME
ssh_pwauth: true
disable_root: false

# Enable root login with password
users:
  - name: root
    plain_text_passwd: root
    lock_passwd: false
    shell: /bin/bash
    sudo: ALL=(ALL) NOPASSWD:ALL

# Set password for root (multiple methods for reliability)
chpasswd:
  list: |
    root:root
  expire: false

# SSH configuration
ssh_authorized_keys: []

# Configure SSH to allow root login and password authentication
write_files:
  - path: /etc/ssh/sshd_config.d/99-root-login.conf
    content: |
      PermitRootLogin yes
      PasswordAuthentication yes
      PubkeyAuthentication yes
    owner: root:root
    permissions: '0644'
EOF

    # Add auto-login configuration if enabled
    if [[ "${AUTO_LOGIN:-true}" == true ]]; then
        cat >>"$tmpd/user-data" <<EOF
  # Auto-login configuration for systemd systems
  - path: /etc/systemd/system/getty@tty1.service.d/autologin.conf
    content: |
      [Service]
      ExecStart=
      ExecStart=-/sbin/agetty --autologin root --noclear %I \$TERM
    owner: root:root
    permissions: '0644'
  - path: /etc/systemd/system/serial-getty@ttyS0.service.d/autologin.conf
    content: |
      [Service]
      ExecStart=
      ExecStart=-/sbin/agetty --autologin root --keep-baud 115200,38400,9600 %I \$TERM
    owner: root:root
    permissions: '0644'
  # Auto-login configuration for older systems (inittab-based)
  - path: /tmp/setup-autologin.sh
    content: |
      #!/bin/bash
      # Backup original inittab if it exists
      if [ -f /etc/inittab ]; then
        cp /etc/inittab /etc/inittab.backup || true
        # Replace getty lines for auto-login
        sed -i 's|^\([^:]*:[^:]*:respawn:\)/sbin/getty|\1/sbin/getty --autologin root|' /etc/inittab 2>/dev/null || true
        sed -i 's|^\([^:]*:[^:]*:respawn:\)/bin/login|\1/bin/login -f root|' /etc/inittab 2>/dev/null || true
      fi
      # For systems using upstart
      if [ -d /etc/init ]; then
        for tty in tty1 ttyS0; do
          if [ -f "/etc/init/\$tty.conf" ]; then
            sed -i 's|exec /sbin/getty|exec /sbin/getty --autologin root|' "/etc/init/\$tty.conf" 2>/dev/null || true
          fi
        done
      fi
    owner: root:root
    permissions: '0755'
EOF
    fi

    # Add startup command configuration if specified
    if [[ -n "${STARTUP_COMMAND:-}" ]]; then
        cat >>"$tmpd/user-data" <<EOF
  # Startup command configuration
  - path: /etc/systemd/system/vm-startup.service
    content: |
      [Unit]
      Description=VM Startup Command
      After=network-online.target
      Wants=network-online.target
      
      [Service]
      Type=oneshot
      ExecStart=/bin/bash -c "${STARTUP_COMMAND//\"/\\\"}"
      User=root
      RemainAfterExit=yes
      
      [Install]
      WantedBy=multi-user.target
    owner: root:root
    permissions: '0644'
  # Alternative startup script for non-systemd systems
  - path: /etc/rc.local
    content: |
      #!/bin/bash
      # VM Startup Command
      ${STARTUP_COMMAND}
      exit 0
    owner: root:root
    permissions: '0755'
  # Profile-based startup (runs when user logs in)
  - path: /root/.bash_profile_startup
    content: |
      #!/bin/bash
      # Check if startup command should run
      if [ ! -f /tmp/.vm_startup_done ]; then
        echo "Running VM startup command..."
        ${STARTUP_COMMAND}
        touch /tmp/.vm_startup_done
      fi
    owner: root:root
    permissions: '0755'
EOF
    fi

    cat >>"$tmpd/user-data" <<EOF

# System configuration commands
runcmd:
  # Set root password multiple times for reliability
  - echo 'root:root' | chpasswd
  - passwd -u root
  - usermod -p '\$6\$rounds=4096\$salt\$hash' root 2>/dev/null || echo 'root:root' | chpasswd
  # Configure SSH
  - sed -i 's/^#*PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config
  - sed -i 's/^#*PasswordAuthentication.*/PasswordAuthentication yes/' /etc/ssh/sshd_config
  - sed -i 's/^#*PubkeyAuthentication.*/PubkeyAuthentication yes/' /etc/ssh/sshd_config
  # Restart SSH service
  - systemctl restart ssh || systemctl restart sshd || service ssh restart || service sshd restart
EOF

    # Add auto-login commands if enabled
    if [[ "${AUTO_LOGIN:-true}" == true ]]; then
        cat >>"$tmpd/user-data" <<EOF
  # Setup auto-login
  - mkdir -p /etc/systemd/system/getty@tty1.service.d
  - mkdir -p /etc/systemd/system/serial-getty@ttyS0.service.d
  - systemctl daemon-reload
  - systemctl enable getty@tty1.service
  - systemctl enable serial-getty@ttyS0.service
  # Run legacy auto-login setup
  - /tmp/setup-autologin.sh
  # Restart getty services
  - systemctl restart getty@tty1.service || true
  - systemctl restart serial-getty@ttyS0.service || true
EOF
    fi

    # Add startup command setup if specified
    if [[ -n "${STARTUP_COMMAND:-}" ]]; then
        cat >>"$tmpd/user-data" <<EOF
  # Setup startup command service
  - systemctl enable vm-startup.service || true
  - systemctl start vm-startup.service || true
  # Setup rc.local for non-systemd systems
  - chmod +x /etc/rc.local || true
  # Add startup command to bash profile
  - echo 'source /root/.bash_profile_startup 2>/dev/null || true' >> /root/.bashrc
  - echo 'source /root/.bash_profile_startup 2>/dev/null || true' >> /root/.bash_profile
EOF
    fi

    cat >>"$tmpd/user-data" <<EOF
  # Final status message
  - echo "VM setup complete with root/root credentials"
EOF

    if [[ "${AUTO_LOGIN:-true}" == true ]]; then
        cat >>"$tmpd/user-data" <<EOF
  - echo "Auto-login enabled for console access"
EOF
    fi

    if [[ -n "${STARTUP_COMMAND:-}" ]]; then
        cat >>"$tmpd/user-data" <<EOF
  - echo "Startup command configured: ${STARTUP_COMMAND}"
EOF
    fi

    cat >>"$tmpd/user-data" <<EOF

# Network configuration
preserve_hostname: false
EOF

    # Create meta-data with unique instance-id
    cat >"$tmpd/meta-data" <<EOF
instance-id: ${VM_NAME:-vm}-${iid}
local-hostname: $HOSTNAME
EOF

    # Create seed ISO with cloud-localds or fallback to genisoimage/mkisofs
    if command -v cloud-localds >/dev/null 2>&1; then
        cloud-localds "$SEED_FILE" "$tmpd/user-data" "$tmpd/meta-data" || {
            print_status "ERROR" "cloud-localds failed"
            rm -rf "$tmpd"
            return 1
        }
    elif command -v genisoimage >/dev/null 2>&1 || command -v mkisofs >/dev/null 2>&1; then
        if command -v genisoimage >/dev/null 2>&1; then
            genisoimage -output "$SEED_FILE" -volid cidata -joliet -rock "$tmpd/user-data" "$tmpd/meta-data" >/dev/null 2>&1 || {
                print_status "ERROR" "genisoimage failed"
                rm -rf "$tmpd"
                return 1
            }
        else
            mkisofs -output "$SEED_FILE" -volid cidata -joliet -rock "$tmpd/user-data" "$tmpd/meta-data" >/dev/null 2>&1 || {
                print_status "ERROR" "mkisofs failed"
                rm -rf "$tmpd"
                return 1
            }
        fi
    else
        print_status "ERROR" "No tool to create cloud-init seed (install cloud-localds or genisoimage/mkisofs)."
        rm -rf "$tmpd"
        return 1
    fi

    rm -rf "$tmpd"
    local autologin_status=""
    if [[ "${AUTO_LOGIN:-true}" == true ]]; then
        autologin_status=" with auto-login"
    fi
    print_status "INFO" "Cloud-init seed created: $SEED_FILE (instance-id ${VM_NAME:-vm}-${iid})$autologin_status"
    return 0
}

# Function to start a VM
start_vm() {
    local vm_name=$1

    if load_vm_config "$vm_name"; then
        # Always use root/root credentials
        USERNAME="root"
        PASSWORD="root"

        print_status "INFO" "Starting VM: $vm_name"
        if [[ "${AUTO_LOGIN:-true}" == true ]]; then
            print_status "INFO" "Auto-login console enabled - no manual login required"
        fi
        print_status "INFO" "SSH: ssh -p $SSH_PORT $USERNAME@localhost"
        print_status "INFO" "Username: $USERNAME"
        print_status "INFO" "Password: $PASSWORD"

        if [[ ! -f "$IMG_FILE" ]]; then
            print_status "ERROR" "VM image file not found: $IMG_FILE"
            return 1
        fi

        # Recreate cloud-init seed for each start to ensure root/root is set
        print_status "INFO" "Creating fresh cloud-init seed for this start..."
        create_cloud_init_seed || { print_status "ERROR" "Failed to create seed"; return 1; }

        # Build qemu command
        local qemu_cmd=(
            qemu-system-x86_64
            -enable-kvm
            -m "$MEMORY"
            -smp "$CPUS"
            -cpu host
            -drive "file=$IMG_FILE,format=qcow2,if=virtio"
            -cdrom "$SEED_FILE"
            -boot order=c
            -device virtio-net-pci,netdev=n0
            -netdev "user,id=n0,hostfwd=tcp::$SSH_PORT-:22"
        )

        # Additional port forwards
        if [[ -n "${PORT_FORWARDS:-}" ]]; then
            local net_index=1
            IFS=',' read -ra forwards <<< "$PORT_FORWARDS"
            for forward in "${forwards[@]}"; do
                IFS=':' read -r host_port guest_port _ <<< "$forward"
                if [[ -z "$host_port" || -z "$guest_port" ]]; then
                    print_status "WARN" "Invalid port forward entry: $forward (skipping)"
                    continue
                fi
                qemu_cmd+=(-device "virtio-net-pci,netdev=n${net_index}")
                qemu_cmd+=(-netdev "user,id=n${net_index},hostfwd=tcp::${host_port}-${guest_port}")
                ((net_index++))
            done
        fi

        # GUI or console mode
        if [[ "${GUI_MODE:-false}" == true ]]; then
            qemu_cmd+=(-vga virtio -display gtk,gl=on)
            print_status "INFO" "GUI mode enabled"
        else
            qemu_cmd+=(-nographic -serial mon:stdio)
            if [[ "${AUTO_LOGIN:-true}" == true ]]; then
                print_status "INFO" "Console mode with auto-login enabled"
            else
                print_status "INFO" "Console mode (nographic). QEMU output will show guest console."
            fi
        fi

        # Performance enhancements
        qemu_cmd+=(
            -device virtio-balloon-pci
            -object rng-random,filename=/dev/urandom,id=rng0
            -device virtio-rng-pci,rng=rng0
        )

        # Start the VM
        "${qemu_cmd[@]}"
        
        print_status "INFO" "VM $vm_name has been shut down"
    fi
}

# Function to delete a VM
delete_vm() {
    local vm_name=$1
    
    print_status "WARN" "This will permanently delete VM '$vm_name' and all its data!"
    read -p "$(print_status "INPUT" "Are you sure? (y/N): ")" -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        if load_vm_config "$vm_name"; then
            rm -f "$IMG_FILE" "$SEED_FILE" "$VM_DIR/$vm_name.conf"
            print_status "SUCCESS" "VM '$vm_name' has been deleted"
        fi
    else
        print_status "INFO" "Deletion cancelled"
    fi
}

# Function to show VM info
show_vm_info() {
    local vm_name=$1
    
    if load_vm_config "$vm_name"; then
        echo
        print_status "INFO" "VM Information: $vm_name"
        echo "=========================================="
        echo "OS: $OS_TYPE"
        echo "Hostname: $HOSTNAME"
        echo "Username: root (hardcoded)"
        echo "Password: root (hardcoded)"
        echo "SSH Port: $SSH_PORT"
        echo "Memory: $MEMORY MB"
        echo "CPUs: $CPUS"
        echo "Disk: $DISK_SIZE"
        echo "GUI Mode: $GUI_MODE"
        echo "Auto-Login Console: ${AUTO_LOGIN:-true}"
        echo "Auto-Start: ${AUTO_START:-false}"
        if [[ -n "${STARTUP_COMMAND:-}" ]]; then
            echo "Startup Command: $STARTUP_COMMAND"
        fi
        echo "Port Forwards: ${PORT_FORWARDS:-None}"
        echo "Created: $CREATED"
        echo "Image File: $IMG_FILE"
        echo "Seed File: $SEED_FILE"
        echo "=========================================="
        echo
        read -p "$(print_status "INPUT" "Press Enter to continue...")"
    fi
}

# Function to check if VM is running
is_vm_running() {
    local vm_name=$1
    if pgrep -f "qemu-system-x86_64.*$vm_name" >/dev/null; then
        return 0
    else
        return 1
    fi
}

# Function to stop a running VM
stop_vm() {
    local vm_name=$1
    
    if load_vm_config "$vm_name"; then
        if is_vm_running "$vm_name"; then
            print_status "INFO" "Stopping VM: $vm_name"
            pkill -f "qemu-system-x86_64.*$IMG_FILE"
            sleep 2
            if is_vm_running "$vm_name"; then
                print_status "WARN" "VM did not stop gracefully, forcing termination..."
                pkill -9 -f "qemu-system-x86_64.*$IMG_FILE"
            fi
            print_status "SUCCESS" "VM $vm_name stopped"
        else
            print_status "INFO" "VM $vm_name is not running"
        fi
    fi
}

# Function to edit VM configuration
edit_vm_config() {
    local vm_name=$1
    
    if load_vm_config "$vm_name"; then
        print_status "INFO" "Editing VM: $vm_name"
        
        while true; do
            echo "What would you like to edit?"
            echo "  1) Hostname"
            echo "  2) SSH Port"
            echo "  3) GUI Mode"
            echo "  4) Auto-Login Console"
            echo "  5) Auto-Start Setting"
            echo "  6) Startup Command"
            echo "  7) Port Forwards"
            echo "  8) Memory (RAM)"
            echo "  9) CPU Count"
            echo " 10) Disk Size"
            echo "  0) Back to main menu"
            echo
            print_status "INFO" "Username and password are hardcoded as root/root"
            
            read -p "$(print_status "INPUT" "Enter your choice: ")" edit_choice
            
            case $edit_choice in
                1)
                    while true; do
                        read -p "$(print_status "INPUT" "Enter new hostname (current: $HOSTNAME): ")" new_hostname
                        new_hostname="${new_hostname:-$HOSTNAME}"
                        if validate_input "name" "$new_hostname"; then
                            HOSTNAME="$new_hostname"
                            break
                        fi
                    done
                    ;;
                2)
                    while true; do
                        read -p "$(print_status "INPUT" "Enter new SSH port (current: $SSH_PORT): ")" new_ssh_port
                        new_ssh_port="${new_ssh_port:-$SSH_PORT}"
                        if validate_input "port" "$new_ssh_port"; then
                            if [ "$new_ssh_port" != "$SSH_PORT" ] && ss -tln 2>/dev/null | grep -q ":$new_ssh_port "; then
                                print_status "ERROR" "Port $new_ssh_port is already in use"
                            else
                                SSH_PORT="$new_ssh_port"
                                break
                            fi
                        fi
                    done
                    ;;
                3)
                    while true; do
                        read -p "$(print_status "INPUT" "Enable GUI mode? (y/n, current: $GUI_MODE): ")" gui_input
                        gui_input="${gui_input:-}"
                        if [[ "$gui_input" =~ ^[Yy]$ ]]; then 
                            GUI_MODE=true
                            break
                        elif [[ "$gui_input" =~ ^[Nn]$ ]]; then
                            GUI_MODE=false
                            break
                        elif [ -z "$gui_input" ]; then
                            break
                        else
                            print_status "ERROR" "Please answer y or n"
                        fi
                    done
                    ;;
                4)
                    while true; do
                        read -p "$(print_status "INPUT" "Enable auto-login console? (y/n, current: ${AUTO_LOGIN:-true}): ")" autologin_input
                        autologin_input="${autologin_input:-}"
                        if [[ "$autologin_input" =~ ^[Yy]$ ]]; then 
                            AUTO_LOGIN=true
                            break
                        elif [[ "$autologin_input" =~ ^[Nn]$ ]]; then
                            AUTO_LOGIN=false
                            break
                        elif [ -z "$autologin_input" ]; then
                            break
                        else
                            print_status "ERROR" "Please answer y or n"
                        fi
                    done
                    ;;
                5)
                    while true; do
                        read -p "$(print_status "INPUT" "Set as auto-start VM? (y/n, current: ${AUTO_START:-false}): ")" autostart_input
                        autostart_input="${autostart_input:-}"
                        if [[ "$autostart_input" =~ ^[Yy]$ ]]; then 
                            AUTO_START=true
                            break
                        elif [[ "$autostart_input" =~ ^[Nn]$ ]]; then
                            AUTO_START=false
                            STARTUP_COMMAND=""  # Clear startup command if auto-start is disabled
                            break
                        elif [ -z "$autostart_input" ]; then
                            break
                        else
                            print_status "ERROR" "Please answer y or n"
                        fi
                    done
                    ;;
                6)
                    if [[ "${AUTO_START:-false}" == true ]]; then
                        read -p "$(print_status "INPUT" "Enter startup command (current: ${STARTUP_COMMAND:-None}): ")" new_startup_command
                        STARTUP_COMMAND="${new_startup_command:-$STARTUP_COMMAND}"
                    else
                        print_status "WARN" "Auto-start must be enabled to set a startup command"
                        print_status "INFO" "Enable auto-start first (option 5)"
                    fi
                    ;;
                9)
                    read -p "$(print_status "INPUT" "Additional port forwards (current: ${PORT_FORWARDS:-None}): ")" new_port_forwards
                    PORT_FORWARDS="${new_port_forwards:-$PORT_FORWARDS}"
                    ;;
                10)
                    while true; do
                        read -p "$(print_status "INPUT" "Enter new memory in MB (current: $MEMORY): ")" new_memory
                        new_memory="${new_memory:-$MEMORY}"
                        if validate_input "number" "$new_memory"; then
                            MEMORY="$new_memory"
                            break
                        fi
                    done
                    ;;
                7)
                    while true; do
                        read -p "$(print_status "INPUT" "Enter new CPU count (current: $CPUS): ")" new_cpus
                        new_cpus="${new_cpus:-$CPUS}"
                        if validate_input "number" "$new_cpus"; then
                            CPUS="$new_cpus"
                            break
                        fi
                    done
                    ;;
                8)
                    while true; do
                        read -p "$(print_status "INPUT" "Enter new disk size (current: $DISK_SIZE): ")" new_disk_size
                        new_disk_size="${new_disk_size:-$DISK_SIZE}"
                        if validate_input "size" "$new_disk_size"; then
                            DISK_SIZE="$new_disk_size"
                            break
                        fi
                    done
                    ;;
                0)
                    return 0
                    ;;
                *)
                    print_status "ERROR" "Invalid selection"
                    continue
                    ;;
            esac
            
            # Save configuration
            save_vm_config
            
            read -p "$(print_status "INPUT" "Continue editing? (y/N): ")" continue_editing
            if [[ ! "$continue_editing" =~ ^[Yy]$ ]]; then
                break
            fi
        done
    fi
}

# Function to show VM performance metrics
resize_vm_disk() {
    local vm_name=$1
    
    if load_vm_config "$vm_name"; then
        print_status "INFO" "Current disk size: $DISK_SIZE"
        
        while true; do
            read -p "$(print_status "INPUT" "Enter new disk size (e.g., 50G): ")" new_disk_size
            if validate_input "size" "$new_disk_size"; then
                if [[ "$new_disk_size" == "$DISK_SIZE" ]]; then
                    print_status "INFO" "New disk size is the same as current size. No changes made."
                    return 0
                fi
                
                print_status "INFO" "Resizing disk to $new_disk_size..."
                if qemu-img resize "$IMG_FILE" "$new_disk_size"; then
                    DISK_SIZE="$new_disk_size"
                    save_vm_config
                    print_status "SUCCESS" "Disk resized successfully to $new_disk_size"
                else
                    print_status "ERROR" "Failed to resize disk"
                    return 1
                fi
                break
            fi
        done
    fi
}

# Function to auto-start designated VM
auto_start_vm() {
    local vms=($(get_vm_list))
    local autostart_vm=""
    
    # Find the auto-start VM
    for vm in "${vms[@]}"; do
        if load_vm_config "$vm"; then
            if [[ "${AUTO_START:-false}" == true ]]; then
                if [[ -n "$autostart_vm" ]]; then
                    print_status "WARN" "Multiple VMs set for auto-start. Using first found: $autostart_vm"
                    break
                fi
                autostart_vm="$vm"
            fi
        fi
    done
    
    if [[ -n "$autostart_vm" ]]; then
        print_status "INFO" "Auto-starting VM: $autostart_vm"
        start_vm "$autostart_vm"
    else
        print_status "INFO" "No VM configured for auto-start"
        main_menu
    fi
}
show_vm_performance() {
    local vm_name=$1
    
    if load_vm_config "$vm_name"; then
        if is_vm_running "$vm_name"; then
            print_status "INFO" "Performance metrics for VM: $vm_name"
            echo "=========================================="
            
            local qemu_pid=$(pgrep -f "qemu-system-x86_64.*$IMG_FILE")
            if [[ -n "$qemu_pid" ]]; then
                echo "QEMU Process Stats:"
                ps -p "$qemu_pid" -o pid,%cpu,%mem,sz,rss,vsz,cmd --no-headers
                echo
                
                echo "Memory Usage:"
                free -h
                echo
                
                echo "Disk Usage:"
                df -h "$IMG_FILE" 2>/dev/null || du -h "$IMG_FILE"
            else
                print_status "ERROR" "Could not find QEMU process for VM $vm_name"
            fi
        else
            print_status "INFO" "VM $vm_name is not running"
            echo "Configuration:"
            echo "  Memory: $MEMORY MB"
            echo "  CPUs: $CPUS"
            echo "  Disk: $DISK_SIZE"
            echo "  Auto-Login: ${AUTO_LOGIN:-true}"
            echo "  Auto-Start: ${AUTO_START:-false}"
            if [[ -n "${STARTUP_COMMAND:-}" ]]; then
                echo "  Startup Command: ${STARTUP_COMMAND}"
            fi
        fi
        echo "=========================================="
        read -p "$(print_status "INPUT" "Press Enter to continue...")"
    fi
}

# Function to toggle auto-login for existing VM
toggle_autologin() {
    local vm_name=$1
    
    if load_vm_config "$vm_name"; then
        local current_status="${AUTO_LOGIN:-true}"
        print_status "INFO" "Current auto-login status for VM '$vm_name': $current_status"
        
        while true; do
            read -p "$(print_status "INPUT" "Enable auto-login console? (y/n): ")" autologin_input
            if [[ "$autologin_input" =~ ^[Yy]$ ]]; then 
                AUTO_LOGIN=true
                break
            elif [[ "$autologin_input" =~ ^[Nn]$ ]]; then
                AUTO_LOGIN=false
                break
            else
                print_status "ERROR" "Please answer y or n"
            fi
        done
        
        save_vm_config
        print_status "SUCCESS" "Auto-login setting updated for VM '$vm_name': $AUTO_LOGIN"
        print_status "INFO" "Changes will take effect on next VM start"
    fi
}

# Main menu function
main_menu() {
    while true; do
        display_header
        
        local vms=($(get_vm_list))
        local vm_count=${#vms[@]}
        
        if [ $vm_count -gt 0 ]; then
            print_status "INFO" "Found $vm_count existing VM(s):"
            for i in "${!vms[@]}"; do
                local status="Stopped"
                if is_vm_running "${vms[$i]}"; then
                    status="Running"
                fi
                # Load config to show auto-login and auto-start status
                if load_vm_config "${vms[$i]}"; then
                    local status_tags=""
                    if [[ "${AUTO_LOGIN:-true}" == true ]]; then
                        status_tags="$status_tags[Auto-Login]"
                    fi
                    if [[ "${AUTO_START:-false}" == true ]]; then
                        status_tags="$status_tags[Auto-Start]"
                    fi
                    printf "  %2d) %s (%s)%s\n" $((i+1)) "${vms[$i]}" "$status" "$status_tags"
                fi
            done
            echo
        fi
        
        echo "Main Menu:"
        echo "  1) Create a new VM"
        if [ $vm_count -gt 0 ]; then
            echo "  2) Start a VM"
            echo "  3) Stop a VM"
            echo "  4) Show VM info"
            echo "  5) Edit VM configuration"
            echo "  6) Delete a VM"
            echo "  7) Resize VM disk"
            echo "  8) Show VM performance"
            echo "  9) Toggle auto-login console"
        fi
        echo " 99) Auto-start VM (if configured)"
        echo "  0) Exit"
        echo
        print_status "INFO" "All VMs use root/root credentials by default"
        print_status "INFO" "Auto-login console eliminates the need for manual login at VM console"
        print_status "INFO" "Use option 99 to auto-start the designated VM, or --autostart flag"
        
        read -p "$(print_status "INPUT" "Enter your choice: ")" choice
        
        case $choice in
            1)
                create_new_vm
                ;;
            2)
                if [ $vm_count -gt 0 ]; then
                    read -p "$(print_status "INPUT" "Enter VM number to start: ")" vm_num
                    if [[ "$vm_num" =~ ^[0-9]+$ ]] && [ "$vm_num" -ge 1 ] && [ "$vm_num" -le $vm_count ]; then
                        start_vm "${vms[$((vm_num-1))]}"
                    else
                        print_status "ERROR" "Invalid selection"
                    fi
                fi
                ;;
            3)
                if [ $vm_count -gt 0 ]; then
                    read -p "$(print_status "INPUT" "Enter VM number to stop: ")" vm_num
                    if [[ "$vm_num" =~ ^[0-9]+$ ]] && [ "$vm_num" -ge 1 ] && [ "$vm_num" -le $vm_count ]; then
                        stop_vm "${vms[$((vm_num-1))]}"
                    else
                        print_status "ERROR" "Invalid selection"
                    fi
                fi
                ;;
            4)
                if [ $vm_count -gt 0 ]; then
                    read -p "$(print_status "INPUT" "Enter VM number to show info: ")" vm_num
                    if [[ "$vm_num" =~ ^[0-9]+$ ]] && [ "$vm_num" -ge 1 ] && [ "$vm_num" -le $vm_count ]; then
                        show_vm_info "${vms[$((vm_num-1))]}"
                    else
                        print_status "ERROR" "Invalid selection"
                    fi
                fi
                ;;
            5)
                if [ $vm_count -gt 0 ]; then
                    read -p "$(print_status "INPUT" "Enter VM number to edit: ")" vm_num
                    if [[ "$vm_num" =~ ^[0-9]+$ ]] && [ "$vm_num" -ge 1 ] && [ "$vm_num" -le $vm_count ]; then
                        edit_vm_config "${vms[$((vm_num-1))]}"
                    else
                        print_status "ERROR" "Invalid selection"
                    fi
                fi
                ;;
            6)
                if [ $vm_count -gt 0 ]; then
                    read -p "$(print_status "INPUT" "Enter VM number to delete: ")" vm_num
                    if [[ "$vm_num" =~ ^[0-9]+$ ]] && [ "$vm_num" -ge 1 ] && [ "$vm_num" -le $vm_count ]; then
                        delete_vm "${vms[$((vm_num-1))]}"
                    else
                        print_status "ERROR" "Invalid selection"
                    fi
                fi
                ;;
            7)
                if [ $vm_count -gt 0 ]; then
                    read -p "$(print_status "INPUT" "Enter VM number to resize disk: ")" vm_num
                    if [[ "$vm_num" =~ ^[0-9]+$ ]] && [ "$vm_num" -ge 1 ] && [ "$vm_num" -le $vm_count ]; then
                        resize_vm_disk "${vms[$((vm_num-1))]}"
                    else
                        print_status "ERROR" "Invalid selection"
                    fi
                fi
                ;;
            8)
                if [ $vm_count -gt 0 ]; then
                    read -p "$(print_status "INPUT" "Enter VM number to show performance: ")" vm_num
                    if [[ "$vm_num" =~ ^[0-9]+$ ]] && [ "$vm_num" -ge 1 ] && [ "$vm_num" -le $vm_count ]; then
                        show_vm_performance "${vms[$((vm_num-1))]}"
                    else
                        print_status "ERROR" "Invalid selection"
                    fi
                fi
                ;;
            9)
                if [ $vm_count -gt 0 ]; then
                    read -p "$(print_status "INPUT" "Enter VM number to toggle auto-login: ")" vm_num
                    if [[ "$vm_num" =~ ^[0-9]+$ ]] && [ "$vm_num" -ge 1 ] && [ "$vm_num" -le $vm_count ]; then
                        toggle_autologin "${vms[$((vm_num-1))]}"
                    else
                        print_status "ERROR" "Invalid selection"
                    fi
                fi
                ;;
            99)
                auto_start_vm
                ;;
            0)
                print_status "INFO" "Goodbye!"
                exit 0
                ;;
            *)
                print_status "ERROR" "Invalid option"
                ;;
        esac
        
        read -p "$(print_status "INPUT" "Press Enter to continue...")"
    done
}

# Set trap to cleanup on exit
trap cleanup EXIT

# Check dependencies
check_dependencies

# Initialize paths
VM_DIR="${VM_DIR:-$HOME/vms}"
mkdir -p "$VM_DIR"

# Supported OS list
declare -A OS_OPTIONS=(
    ["Ubuntu 22.04"]="ubuntu|jammy|https://cloud-images.ubuntu.com/jammy/current/jammy-server-cloudimg-amd64.img|ubuntu22|ubuntu|ubuntu"
    ["Ubuntu 24.04"]="ubuntu|noble|https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img|ubuntu24|ubuntu|ubuntu"
    ["Debian 11"]="debian|bullseye|https://cloud.debian.org/images/cloud/bullseye/latest/debian-11-generic-amd64.qcow2|debian11|debian|debian"
    ["Debian 12"]="debian|bookworm|https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-generic-amd64.qcow2|debian12|debian|debian"
    ["Fedora 40"]="fedora|40|https://download.fedoraproject.org/pub/fedora/linux/releases/40/Cloud/x86_64/images/Fedora-Cloud-Base-40-1.14.x86_64.qcow2|fedora40|fedora|fedora"
    ["CentOS Stream 9"]="centos|stream9|https://cloud.centos.org/centos/9-stream/x86_64/images/CentOS-Stream-GenericCloud-9-latest.x86_64.qcow2|centos9|centos|centos"
    ["AlmaLinux 9"]="almalinux|9|https://repo.almalinux.org/almalinux/9/cloud/x86_64/images/AlmaLinux-9-GenericCloud-latest.x86_64.qcow2|almalinux9|alma|alma"
    ["Rocky Linux 9"]="rockylinux|9|https://download.rockylinux.org/pub/rocky/9/images/x86_64/Rocky-9-GenericCloud.latest.x86_64.qcow2|rocky9|rocky|rocky"
)

# Check for command line arguments
if [[ "${1:-}" == "--autostart" ]]; then
    auto_start_vm
else
    # Start the main menu
    main_menu
fi
