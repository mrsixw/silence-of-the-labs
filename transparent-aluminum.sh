#!/bin/bash

set -euo pipefail

# Configuration
PYTHON_VERSION="${PYTHON_VERSION:-3.12.0}"
VENV_NAME="${VENV_NAME:-pytorch-dev}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="${WORK_DIR:-${SCRIPT_DIR}/workspace}"

# AO repo configuration
AO_COMMIT="${AO_COMMIT:-e1cb44ab84eee0a3573bb161d65c18661dc4a307}"
AO_PATCH_URL="${AO_PATCH_URL:-https://github.com/pytorch/ao/commit/738d7f2c5a48367822f2bf9d538160d19f02341e.patch}"
# Torchchat repo configuration
TORCHCHAT_COMMIT="${TORCHCHAT_COMMIT:-925b7bd73f110dd1fb378ef80d17f0c6a47031a6}"
# Space-separated list of patch URLs, e.g. "url1 url2"
TORCHCHAT_PATCH_URLS="${TORCHCHAT_PATCH_URLS:-}" # Add patch URLs here as needed

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

log() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

error() {
    echo -e "${RED}[ERROR]${NC} $1" >&2
}

# Function to install pyenv
install_pyenv() {
    log "Checking pyenv installation..."

    if command -v pyenv >/dev/null 2>&1; then
        log "pyenv is already installed"
        return 0
    fi

    log "Installing pyenv..."

    # Install pyenv using the official installer
    if command -v curl >/dev/null 2>&1; then
        curl https://pyenv.run | bash
    elif command -v wget >/dev/null 2>&1; then
        wget -qO- https://pyenv.run | bash
    else
        error "Neither curl nor wget found. Please install one of them."
        return 1
    fi

    # Add pyenv to PATH for current session
    export PYENV_ROOT="$HOME/.pyenv"
    export PATH="$PYENV_ROOT/bin:$PATH"
    eval "$(pyenv init -)"
    eval "$(pyenv virtualenv-init -)"

    log "pyenv installed successfully"
}

# Function to install Python version
install_python_version() {
    log "Setting up Python ${PYTHON_VERSION}..."

    # Initialize pyenv
    export PYENV_ROOT="$HOME/.pyenv"
    export PATH="$PYENV_ROOT/bin:$PATH"
    eval "$(pyenv init -)"
    eval "$(pyenv virtualenv-init -)"

    # Check if version is already installed
    if pyenv versions --bare | grep -q "^${PYTHON_VERSION}$"; then
        log "Python ${PYTHON_VERSION} is already installed"
    else
        log "Installing Python ${PYTHON_VERSION}..."
        pyenv install "${PYTHON_VERSION}"
    fi

    # Set global Python version
    pyenv global "${PYTHON_VERSION}"
    log "Python ${PYTHON_VERSION} set as global version"
}

# Function to create and activate virtual environment
create_virtualenv() {
    log "Creating virtual environment: ${VENV_NAME}..."

    # Ensure we're using the correct Python version
    export PYENV_ROOT="$HOME/.pyenv"
    export PATH="$PYENV_ROOT/bin:$PATH"
    eval "$(pyenv init -)"
    eval "$(pyenv virtualenv-init -)"
    pyenv global "${PYTHON_VERSION}"

    # Check if virtualenv is installed
    if ! python3 -m virtualenv --version >/dev/null 2>&1; then
        log "virtualenv not found, installing..."
        pip install virtualenv
    else
        log "virtualenv is already installed"
    fi

    # Create virtual environment if it doesn't exist
    VENV_PATH="${WORK_DIR}/${VENV_NAME}"
    if [ ! -d "$VENV_PATH" ]; then
        log "Creating virtualenv at $VENV_PATH"
        python3 -m virtualenv "$VENV_PATH"
    else
        log "Virtual environment ${VENV_NAME} already exists at $VENV_PATH"
    fi

    # Activate virtual environment (zsh compatible)
    # shellcheck source=/dev/null
    source "$VENV_PATH/bin/activate"
    log "Virtual environment ${VENV_NAME} activated"
}

# Function to generate requirements.txt
generate_requirements() {
    log "Generating requirements.txt..."

    mkdir -p "${WORK_DIR}"

    cat > "${WORK_DIR}/requirements.txt" << EOF
jupyterlab>=4.0.0
notebook>=6.4.0
torch>=2.0.0
EOF

    log "requirements.txt generated at ${WORK_DIR}/requirements.txt"
}

# Function to install requirements
install_requirements() {
    log "Installing requirements from requirements.txt..."

    # Ensure pip is up to date
    pip install --upgrade pip

    # Install requirements
    pip install -r "${WORK_DIR}/requirements.txt"

    log "Requirements installed successfully"
}

# Function to clone, patch, and install ao
setup_ao_repo() {
    log "Setting up pytorch/ao repository..."
    cd "${WORK_DIR}"
    if [ ! -d "ao" ]; then
        log "Cloning pytorch/ao repository..."
        git clone https://github.com/pytorch/ao.git
    fi
    log "Checking out commit ${AO_COMMIT} in ao..."
    cd ao
    git fetch --all
    git checkout "${AO_COMMIT}"
    if git apply --check <(curl -sSL "${AO_PATCH_URL}"); then
        log "Applying patch to ao from ${AO_PATCH_URL}..."
        curl -sSL "${AO_PATCH_URL}" | git apply
    else
        warn "Patch already applied or not applicable. Skipping patch."
    fi
    log "Installing patched ao in development mode..."
    python3 setup.py install
    cd ..
}



# Function to clone, patch, and install torchchat
setup_torchchat_repo() {
    log "Setting up pytorch/torchchat repository..."
    cd "${WORK_DIR}"
    if [ ! -d "torchchat" ]; then
        log "Cloning pytorch/torchchat repository..."
        git clone https://github.com/pytorch/torchchat.git
    fi
    log "Checking out commit ${TORCHCHAT_COMMIT} in torchchat..."
    cd torchchat
    git fetch --all
    git checkout "${TORCHCHAT_COMMIT}"
    # Apply torch_nightly_remove.git patch first
    if [ -f "${SCRIPT_DIR}/torch_nightly_remove.git" ]; then
        if git apply --check "${SCRIPT_DIR}/torch_nightly_remove.git"; then
            log "Applying torch_nightly_remove.git patch to torchchat..."
            git apply "${SCRIPT_DIR}/torch_nightly_remove.git"
        else
            warn "torch_nightly_remove.git patch already applied or not applicable. Skipping patch."
        fi
    else
        error "torch_nightly_remove.git patch not found in ${SCRIPT_DIR}. Please add it to the script directory."
        exit 1
    fi
    # Apply patches if any are specified
    if [ -n "$TORCHCHAT_PATCH_URLS" ]; then
        for PATCH_URL in $TORCHCHAT_PATCH_URLS; do
            if git apply --check <(curl -sSL "$PATCH_URL"); then
                log "Applying patch to torchchat from $PATCH_URL..."
                curl -sSL "$PATCH_URL" | git apply
            else
                warn "Patch $PATCH_URL already applied or not applicable. Skipping patch."
            fi
        done
    fi
    log "Installing torchchat in development mode...${PWD}"
    ./install_requirements.sh
    cd ..
}

# Function to clone and install PyTorch repositories
setup_pytorch_repos() {
    log "Setting up PyTorch repositories..."
    setup_ao_repo
    setup_torchchat_repo
    log "PyTorch repositories installed successfully"
}

# Function to ensure cmake is installed
ensure_cmake() {
    log "Checking for cmake installation..."
    if command -v cmake >/dev/null 2>&1; then
        log "cmake is already installed."
        return 0
    fi
    log "cmake not found. Attempting to install via Homebrew..."
    if ! command -v brew >/dev/null 2>&1; then
        error "Homebrew is not installed. Please install Homebrew (https://brew.sh) and rerun this script."
        exit 1
    fi
    brew install cmake
    if command -v cmake >/dev/null 2>&1; then
        log "cmake installed successfully."
    else
        error "cmake installation failed. Please install cmake manually."
        exit 1
    fi
}

# Main function
main() {
    log "Starting Python environment setup..."
    log "Python version: ${PYTHON_VERSION}"
    log "Virtual environment: ${VENV_NAME}"
    log "Working directory: ${WORK_DIR}"

    ensure_cmake
    install_pyenv
    install_python_version
    create_virtualenv
    generate_requirements
    install_requirements
    setup_pytorch_repos

    log "Python environment setup completed successfully!"
    log "To activate the environment in future sessions, run:"
    log "  pyenv activate ${VENV_NAME}"
}

# Execute main function if script is run directly
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
