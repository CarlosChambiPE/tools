#!/usr/bin/env bash
# =============================================================================
# toolsconnectk8s.sh
# Instalador de herramientas para conectarse a Kubernetes en Ubuntu/Linux:
#   → kubectl    (cliente oficial de Kubernetes)
#   → Azure CLI  (az) para autenticación con AKS
#   → kubelogin  (plugin AAD para kubectl + AKS)
#   → k9s        (UI de terminal para Kubernetes)
#
# Uso: bash toolsconnectk8s.sh
# =============================================================================

set -euo pipefail

# ─── Colores ──────────────────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

# ─── Funciones de log ─────────────────────────────────────────────────────────
info()    { echo -e "${CYAN}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }
section() {
  echo ""
  echo -e "${BOLD}${CYAN}── $* ──────────────────────────────────────────${NC}"
}

# ─── Detectar arquitectura ────────────────────────────────────────────────────
detect_arch() {
  local arch
  arch=$(uname -m)
  case "$arch" in
    x86_64)        echo "amd64" ;;
    aarch64|arm64) echo "arm64" ;;
    armv7*)        echo "arm" ;;
    *)             error "Arquitectura no soportada: $arch" ;;
  esac
}

# Variante para kubelogin (usa "x86_64" en lugar de "amd64")
detect_arch_kubelogin() {
  local arch
  arch=$(uname -m)
  case "$arch" in
    x86_64)        echo "linux-amd64" ;;
    aarch64|arm64) echo "linux-arm64" ;;
    armv7*)        echo "linux-arm" ;;
    *)             error "Arquitectura no soportada: $arch" ;;
  esac
}

# ─── Verificar dependencias base ──────────────────────────────────────────────
check_deps() {
  section "Verificando dependencias base"
  local pkgs=()
  for cmd in curl tar unzip gpg apt-transport-https lsb-release; do
    if ! command -v "$cmd" &>/dev/null && ! dpkg -l "$cmd" &>/dev/null 2>&1; then
      pkgs+=("$cmd")
    fi
  done
  if [[ ${#pkgs[@]} -gt 0 ]]; then
    info "Instalando dependencias: ${pkgs[*]}"
    sudo apt-get update -qq
    sudo apt-get install -y "${pkgs[@]}" -qq
  fi
  success "Dependencias base verificadas."
}

# ─── Obtener última versión desde GitHub ──────────────────────────────────────
github_latest_version() {
  local repo="$1"
  curl -fsSL "https://api.github.com/repos/${repo}/releases/latest" \
    | grep '"tag_name"' \
    | sed -E 's/.*"tag_name": *"([^"]+)".*/\1/'
}

# ─── 1. Instalar kubectl ──────────────────────────────────────────────────────
install_kubectl() {
  section "kubectl — Cliente oficial de Kubernetes"

  if command -v kubectl &>/dev/null; then
    local ver
    ver=$(kubectl version --client --short 2>/dev/null | grep -oP 'v[\d.]+' || kubectl version --client 2>/dev/null | grep -oP 'v[\d.]+' | head -1)
    warn "kubectl ya instalado: $ver — omitiendo."
    return
  fi

  local arch
  arch=$(detect_arch)
  info "Descargando la última versión estable de kubectl..."

  local stable_version
  stable_version=$(curl -fsSL "https://dl.k8s.io/release/stable.txt")
  info "Versión estable: $stable_version"

  curl -fsSL "https://dl.k8s.io/release/${stable_version}/bin/linux/${arch}/kubectl" \
    -o /tmp/kubectl

  # Verificar checksum
  curl -fsSL "https://dl.k8s.io/release/${stable_version}/bin/linux/${arch}/kubectl.sha256" \
    -o /tmp/kubectl.sha256
  echo "$(cat /tmp/kubectl.sha256)  /tmp/kubectl" | sha256sum --check --quiet \
    || error "Checksum de kubectl no coincide. Abortando."

  sudo install -o root -g root -m 755 /tmp/kubectl /usr/local/bin/kubectl
  rm -f /tmp/kubectl /tmp/kubectl.sha256

  success "kubectl $stable_version instalado en /usr/local/bin/kubectl"
}

# ─── 2. Instalar Azure CLI ────────────────────────────────────────────────────
install_azcli() {
  section "Azure CLI (az) — Autenticación y gestión de AKS"

  if command -v az &>/dev/null; then
    local ver
    ver=$(az version --query '"azure-cli"' -o tsv 2>/dev/null || echo "desconocida")
    warn "Azure CLI ya instalado: $ver — omitiendo."
    return
  fi

  info "Instalando Azure CLI via script oficial de Microsoft..."

  # Método oficial: script de instalación de Microsoft
  curl -fsSL https://aka.ms/InstallAzureCLIDeb | sudo bash

  success "Azure CLI instalado: $(az version --query '"azure-cli"' -o tsv 2>/dev/null)"
}

# ─── 3. Instalar kubelogin ────────────────────────────────────────────────────
install_kubelogin() {
  section "kubelogin — Plugin AAD para kubectl + AKS"

  if command -v kubelogin &>/dev/null; then
    local ver
    ver=$(kubelogin --version 2>/dev/null | head -1 || echo "desconocida")
    warn "kubelogin ya instalado: $ver — omitiendo."
    return
  fi

  local arch_kl version tmp_dir zip_file
  arch_kl=$(detect_arch_kubelogin)
  info "Consultando última versión de kubelogin en GitHub..."
  version=$(github_latest_version "Azure/kubelogin")
  [[ -z "$version" ]] && error "No se pudo obtener la versión de kubelogin."
  info "Última versión: $version"

  zip_file="kubelogin-${arch_kl}.zip"
  tmp_dir=$(mktemp -d)
  trap 'rm -rf "$tmp_dir"' RETURN

  local download_url="https://github.com/Azure/kubelogin/releases/download/${version}/${zip_file}"
  info "Descargando $zip_file..."
  curl -fsSL "$download_url" -o "${tmp_dir}/${zip_file}" \
    || error "Fallo al descargar kubelogin desde: $download_url"

  info "Extrayendo binario..."
  unzip -q "${tmp_dir}/${zip_file}" -d "${tmp_dir}"

  # El binario queda en bin/<arch>/kubelogin
  local binary
  binary=$(find "$tmp_dir" -name "kubelogin" -type f | head -1)
  [[ -z "$binary" ]] && error "Binario kubelogin no encontrado tras extracción."

  sudo install -m 755 "$binary" /usr/local/bin/kubelogin

  success "kubelogin $version instalado en /usr/local/bin/kubelogin"
}

# ─── 4. Instalar k9s ─────────────────────────────────────────────────────────
install_k9s() {
  section "k9s — UI de terminal para Kubernetes"

  local arch version tarball download_url tmp_dir

  arch=$(detect_arch)
  info "Consultando última versión de k9s en GitHub..."
  version=$(github_latest_version "derailed/k9s")
  [[ -z "$version" ]] && error "No se pudo obtener la versión de k9s."
  info "Última versión: $version"

  if command -v k9s &>/dev/null; then
    local current
    current=$(k9s version --short 2>/dev/null | grep -oP 'v[\d.]+' | head -1 || echo "desconocida")
    if [[ "$current" == "$version" ]]; then
      warn "k9s $version ya instalado y actualizado — omitiendo."
      return
    else
      warn "k9s instalado: $current → actualizando a $version"
    fi
  fi

  tarball="k9s_Linux_${arch}.tar.gz"
  download_url="https://github.com/derailed/k9s/releases/download/${version}/${tarball}"
  tmp_dir=$(mktemp -d)
  trap 'rm -rf "$tmp_dir"' RETURN

  info "Descargando $tarball..."
  curl -fsSL "$download_url" -o "${tmp_dir}/${tarball}" \
    || error "Fallo al descargar k9s desde: $download_url"

  info "Extrayendo binario..."
  tar -xzf "${tmp_dir}/${tarball}" -C "$tmp_dir"

  sudo install -m 755 "${tmp_dir}/k9s" /usr/local/bin/k9s

  success "k9s $version instalado en /usr/local/bin/k9s"
}

# ─── Resumen final ────────────────────────────────────────────────────────────
print_summary() {
  echo ""
  echo -e "${BOLD}${GREEN}╔══════════════════════════════════════════════════╗${NC}"
  echo -e "${BOLD}${GREEN}║           Instalación completada ✓               ║${NC}"
  echo -e "${BOLD}${GREEN}╚══════════════════════════════════════════════════╝${NC}"
  echo ""

  local tools=("kubectl" "az" "kubelogin" "k9s")
  for tool in "${tools[@]}"; do
    if command -v "$tool" &>/dev/null; then
      echo -e "  ${GREEN}✔${NC}  ${BOLD}$tool${NC} → $(command -v "$tool")"
    else
      echo -e "  ${RED}✘${NC}  ${BOLD}$tool${NC} → no encontrado en PATH"
    fi
  done

  echo ""
  echo -e "${CYAN}Próximos pasos para conectarte a AKS:${NC}"
  echo -e "  1. ${YELLOW}az login${NC}                                  # Autenticarte en Azure"
  echo -e "  2. ${YELLOW}az aks get-credentials --resource-group <RG> --name <CLUSTER>${NC}"
  echo -e "  3. ${YELLOW}kubelogin convert-kubeconfig -l azurecli${NC}  # Convertir kubeconfig para AAD"
  echo -e "  4. ${YELLOW}kubectl get nodes${NC}                         # Verificar conexión al cluster"
  echo -e "  5. ${YELLOW}k9s${NC}                                       # Abrir la UI de terminal"
  echo ""
}

# ─── Main ─────────────────────────────────────────────────────────────────────
main() {
  echo ""
  echo -e "${BOLD}${CYAN}╔══════════════════════════════════════════════════╗${NC}"
  echo -e "${BOLD}${CYAN}║     toolsconnectk8s.sh — Herramientas Kubernetes ║${NC}"
  echo -e "${BOLD}${CYAN}║     kubectl · az cli · kubelogin · k9s           ║${NC}"
  echo -e "${BOLD}${CYAN}╚══════════════════════════════════════════════════╝${NC}"
  echo ""

  check_deps
  install_kubectl
  install_azcli
  install_kubelogin
  install_k9s
  print_summary
}

main "$@"
