# =============================================================================
# DevOps Toolbox
# =============================================================================
# A self-contained development environment image providing consistent versions
# of common DevOps tooling across any machine or IDE that supports Dev Containers.
#
# Base image: Microsoft's official Dev Container base (Ubuntu 24.04 / Noble)
# Includes out of the box: git, zsh, oh-my-zsh, curl, a non-root 'vscode' user
# with sudo, pipx, and common build dependencies.
# =============================================================================

FROM mcr.microsoft.com/devcontainers/base:ubuntu-24.04

# -----------------------------------------------------------------------------
# Architecture detection
# TARGETARCH is set automatically by Docker Buildx during multi-platform builds.
# Values are 'amd64' or 'arm64' — matching the convention used by most tools.
# Tools that use different naming conventions (AWS CLI, gcloud) remap inline.
# -----------------------------------------------------------------------------
ARG TARGETARCH

# -----------------------------------------------------------------------------
# Tool version pins
# Tool versions are pinned in their respective install section to cut down on
# the amount of layer rebuilds when updating a tool.
# -----------------------------------------------------------------------------

# Python version is in the System Packages section below

# -----------------------------------------------------------------------------
# System packages
# Installed in a single layer to minimize image size.
# -----------------------------------------------------------------------------

# Prevent interactive prompts during apt operations
ENV DEBIAN_FRONTEND=noninteractive

ARG PYTHON_VERSION=3.12

RUN apt-get update && apt-get install -y --no-install-recommends \
    # Core utilities
    unzip \
    gnupg \
    software-properties-common \
    ca-certificates \
    lsb-release \
    # Editors and terminal multiplexing
    nano \
    screen \
    # Network and filesystem utilities
    net-tools \
    iputils-ping \
    dnsutils \
    traceroute \
    nmap \
    tcpdump \
    iproute2 \
    rsync \
    yq \
    # Disk usage analysis
    ncdu \
    # Database clients
    # mariadb-client is installed here rather than via the MariaDB Foundation's
    # APT repo (as other tools are) because MariaDB 12.x does not have a stable,
    # version-addressable APT repository URL. The Ubuntu LTS package is used instead.
    mariadb-client \
    postgresql-client-common \
    sqlite3 \
    # Python (explicit version from deadsnakes PPA for pinning control)
    python${PYTHON_VERSION} \
    python${PYTHON_VERSION}-venv \
    python3-pip \
    pipx \
    # Shell completion framework (required for kubectl/terraform completions)
    bash-completion \
    && rm -rf /var/lib/apt/lists/*

# Ensure pipx binaries are on PATH for all subsequent RUN steps and terminals
ENV PATH="/root/.local/bin:/home/vscode/.local/bin:${PATH}"
ENV PIPX_HOME="/usr/local/pipx"
ENV PIPX_BIN_DIR="/usr/local/bin"

# -----------------------------------------------------------------------------
# .NET SDK
# Installed via Microsoft's official install script rather than the Ubuntu apt
# package. The Ubuntu archive only carries the .1xx feature band of the SDK,
# which can cause build failures when projects or extensions require a newer
# band. The install script allows pinning to the full three-part version
# (major.minor.patch, where patch encodes the feature band) so band
# requirements are explicit and fully under our control.
#
# DOTNET_INSTALL_DIR: Install to /usr/local/dotnet so the SDK is accessible
# to all users, not just the user that ran the install script.
# -----------------------------------------------------------------------------\
ARG DOTNET_VERSION=10.0.201

ENV DOTNET_INSTALL_DIR="/usr/local/dotnet"
ENV PATH="${DOTNET_INSTALL_DIR}:${PATH}"
RUN curl -fsSL https://dot.net/v1/dotnet-install.sh -o /tmp/dotnet-install.sh \
    && chmod +x /tmp/dotnet-install.sh \
    && /tmp/dotnet-install.sh \
        --version ${DOTNET_VERSION} \
        --install-dir ${DOTNET_INSTALL_DIR} \
    && rm /tmp/dotnet-install.sh \
    && dotnet --version

# DOTNET_CLI_TELEMETRY_OPTOUT: Disable Microsoft telemetry in the SDK.
# DOTNET_NOLOGO: Suppress the 'Welcome to .NET' banner on first run.
ENV DOTNET_CLI_TELEMETRY_OPTOUT=1
ENV DOTNET_NOLOGO=1

# -----------------------------------------------------------------------------
# PowerShell
# Cross-platform shell and scripting language built on .NET.
# Installed via Microsoft GitHub releases for exact version pinning.
# PowerShell uses x64/arm64 naming — maps from TARGETARCH with a remap
# for amd64 (PowerShell calls it x64).
# URL: https://github.com/PowerShell/PowerShell
# -----------------------------------------------------------------------------
ARG POWERSHELL_VERSION=v7.6.4

RUN PS_ARCH=$([ "${TARGETARCH}" = "arm64" ] && echo "arm64" || echo "x64") \
    && curl -fsSL \
    "https://github.com/PowerShell/PowerShell/releases/download/${POWERSHELL_VERSION}/powershell-${POWERSHELL_VERSION#v}-linux-${PS_ARCH}.tar.gz" \
    -o /tmp/powershell.tar.gz \
    && mkdir -p /usr/local/pwsh \
    && tar -xzf /tmp/powershell.tar.gz -C /usr/local/pwsh \
    && rm /tmp/powershell.tar.gz \
    && ln -s /usr/local/pwsh/pwsh /usr/local/bin/pwsh \
    && pwsh --version

# -----------------------------------------------------------------------------
# gcloud CLI (Google Cloud SDK)
# Installed via Google's versioned archive for exact version pinning.
# gcloud uses x86_64/arm naming — does NOT match TARGETARCH directly.
# Remapped inline: amd64 -> x86_64, arm64 -> arm.
# -----------------------------------------------------------------------------
ARG GCLOUD_VERSION=564.0.0

ENV CLOUDSDK_ROOT_DIR="/usr/local/google-cloud-sdk"
RUN GCLOUD_ARCH=$([ "${TARGETARCH}" = "arm64" ] && echo "arm" || echo "x86_64") \
    && curl -fsSL \
    "https://dl.google.com/dl/cloudsdk/channels/rapid/downloads/google-cloud-cli-${GCLOUD_VERSION}-linux-${GCLOUD_ARCH}.tar.gz" \
    -o /tmp/google-cloud-sdk.tar.gz \
    && tar -xzf /tmp/google-cloud-sdk.tar.gz -C /usr/local \
    && rm /tmp/google-cloud-sdk.tar.gz \
    && ${CLOUDSDK_ROOT_DIR}/install.sh \
        --quiet \
        --usage-reporting=false \
        --path-update=false \
        --bash-completion=false \
    && ${CLOUDSDK_ROOT_DIR}/bin/gcloud version
ENV PATH="${CLOUDSDK_ROOT_DIR}/bin:${PATH}"
ENV CLOUDSDK_CORE_DISABLE_PROMPTS=1

# -----------------------------------------------------------------------------
# Terraform
# Installed via HashiCorp's official binary release (not apt) so we can pin
# to an exact patch version rather than relying on repo availability.
# URL: https://developer.hashicorp.com/terraform
# -----------------------------------------------------------------------------
ARG TERRAFORM_VERSION=1.15.6

RUN curl -fsSL \
    "https://releases.hashicorp.com/terraform/${TERRAFORM_VERSION}/terraform_${TERRAFORM_VERSION}_linux_${TARGETARCH}.zip" \
    -o /tmp/terraform.zip \
    && unzip /tmp/terraform.zip terraform -d /usr/local/bin/ \
    && rm /tmp/terraform.zip \
    && chmod +x /usr/local/bin/terraform \
    && terraform version

# -----------------------------------------------------------------------------
# Terragrunt
# Thin wrapper around Terraform and OpenTofu that provides state management,
# DRY configuration via includes, and CLI ergonomics. Installed via direct
# binary download from GitHub releases for exact version pinning.
# Terragrunt uses amd64/arm64 naming — maps directly from TARGETARCH.
# URL: https://terragrunt.gruntwork.io
# -----------------------------------------------------------------------------
# The terragrunt version specifically does NOT have the v prefix
ARG TERRAGRUNT_VERSION=1.0.8

RUN curl -fsSL \
    "https://github.com/gruntwork-io/terragrunt/releases/download/v${TERRAGRUNT_VERSION}/terragrunt_linux_${TARGETARCH}" \
    -o /tmp/terragrunt \
    && curl -fsSL \
    "https://github.com/gruntwork-io/terragrunt/releases/download/v${TERRAGRUNT_VERSION}/SHA256SUMS" \
    -o /tmp/terragrunt_SHA256SUMS \
    && EXPECTED=$(grep "terragrunt_linux_${TARGETARCH}$" /tmp/terragrunt_SHA256SUMS | awk '{print $1}') \
    && [ -n "${EXPECTED}" ] \
    && echo "${EXPECTED}  /tmp/terragrunt" | sha256sum -c \
    && install -m 755 /tmp/terragrunt /usr/local/bin/terragrunt \
    && rm /tmp/terragrunt /tmp/terragrunt_SHA256SUMS \
    && terragrunt --version

# -----------------------------------------------------------------------------
# Packer
# Machine image building tool by HashiCorp. Installed via HashiCorp's official
# binary release for exact version pinning.
# Packer uses amd64/arm64 naming — maps directly from TARGETARCH.
# URL: https://developer.hashicorp.com/packer
# -----------------------------------------------------------------------------
ARG PACKER_VERSION=1.15.3

RUN curl -fsSL \
    "https://releases.hashicorp.com/packer/${PACKER_VERSION}/packer_${PACKER_VERSION}_linux_${TARGETARCH}.zip" \
    -o /tmp/packer.zip \
    && curl -fsSL \
    "https://releases.hashicorp.com/packer/${PACKER_VERSION}/packer_${PACKER_VERSION}_SHA256SUMS" \
    -o /tmp/packer_SHA256SUMS \
    && EXPECTED=$(grep "packer_${PACKER_VERSION}_linux_${TARGETARCH}.zip" /tmp/packer_SHA256SUMS | awk '{print $1}') \
    && echo "${EXPECTED}  /tmp/packer.zip" | sha256sum -c \
    && unzip /tmp/packer.zip packer -d /usr/local/bin/ \
    && rm /tmp/packer.zip /tmp/packer_SHA256SUMS \
    && chmod +x /usr/local/bin/packer \
    && packer version

# -----------------------------------------------------------------------------
# GitHub CLI (gh)
# Installed via official GitHub binary release — single static binary.
# gh uses amd64/arm64 naming — maps directly from TARGETARCH.
# -----------------------------------------------------------------------------
ARG GH_VERSION=2.89.0

RUN curl -fsSL \
    "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_${TARGETARCH}.tar.gz" \
    -o /tmp/gh.tar.gz \
    && tar -xzf /tmp/gh.tar.gz -C /tmp \
    && mv /tmp/gh_${GH_VERSION}_linux_${TARGETARCH}/bin/gh /usr/local/bin/gh \
    && rm -rf /tmp/gh.tar.gz /tmp/gh_${GH_VERSION}_linux_${TARGETARCH} \
    && chmod +x /usr/local/bin/gh \
    && gh version

# -----------------------------------------------------------------------------
# Ansible
# Installed via pipx into an isolated virtualenv so its dependencies cannot
# conflict with project-level Python packages.
# PIPX_HOME/PIPX_BIN_DIR are set above so binaries land in /usr/local/bin,
# making them available to all users including the non-root 'vscode' user.
# -----------------------------------------------------------------------------
ARG ANSIBLE_VERSION=13.5.0

RUN pipx install  --include-deps ansible==${ANSIBLE_VERSION}

# -----------------------------------------------------------------------------
# Ansible Galaxy collections
# Baked in at build time so they are available immediately on container start.
# See dependencies/ansible-requirements.yml for the full list and rationale.
# Project-specific collections should be installed via postCreateCommand using
# a project-level requirements file, not added here.
# -----------------------------------------------------------------------------
COPY dependencies/ansible-requirements.yml /tmp/ansible-requirements.yml
RUN ansible-galaxy collection install \
    -r /tmp/ansible-requirements.yml \
    && rm /tmp/ansible-requirements.yml

# -----------------------------------------------------------------------------
# Azure Ansible collection Python dependencies
# The azure.azcollection ships its own requirements file inside the installed
# collection directory. These must be installed separately after the collection
# is installed — they cannot be pre-listed in python-ansible-requirements.txt
# because the file doesn't exist until the collection is installed, and the
# package versions are tightly managed by the collection itself.
# -----------------------------------------------------------------------------
RUN pipx runpip ansible install \
    -r /usr/local/pipx/venvs/ansible/lib/python${PYTHON_VERSION}/site-packages/ansible_collections/azure/azcollection/requirements.txt

# -----------------------------------------------------------------------------
# Python toolbox packages for Ansible
# Injected into Ansible's pipx virtualenv so Ansible modules (e.g. cloud
# inventory plugins, k8s module) can import them directly.
# See dependencies/python-requirements.txt for the full list and rationale.
# -----------------------------------------------------------------------------
COPY dependencies/python-ansible-requirements.txt /tmp/python-ansible-requirements.txt
RUN pipx runpip ansible install \
    -r /tmp/python-ansible-requirements.txt \
    && rm /tmp/python-ansible-requirements.txt

# -----------------------------------------------------------------------------
# ansible-lint
# Linter for Ansible playbooks, roles and collections. Installed into Ansible's
# existing pipx virtualenv via runpip (not a separate venv) so it shares the
# single ansible-core that runs playbooks — keeping lint and runtime versions
# aligned. runpip creates no PIPX_BIN_DIR links, so the CLI is exposed by a
# manual symlink into /usr/local/bin (available to all users).
#
# Shared-venv drift guard: before the install, the venv's resolved package
# versions are frozen to a constraints file, and the install runs under `-c`
# so pip cannot silently upgrade any existing package — an unsatisfiable
# resolution fails the build loudly. `runpip check` is retained afterward as
# a secondary check of installed-metadata consistency.
# URL: https://github.com/ansible/ansible-lint
# -----------------------------------------------------------------------------
ARG ANSIBLE_LINT_VERSION=26.8.0

RUN pipx runpip ansible freeze > /tmp/ansible-venv-constraints.txt \
    && pipx runpip ansible install \
        -c /tmp/ansible-venv-constraints.txt \
        ansible-lint==${ANSIBLE_LINT_VERSION} \
    && pipx runpip ansible check \
    && ln -s /usr/local/pipx/venvs/ansible/bin/ansible-lint /usr/local/bin/ansible-lint \
    && ansible-lint --version \
    && (grep -q 'PYTHON_ARGCOMPLETE_OK' /usr/local/pipx/venvs/ansible/bin/ansible-lint \
        || echo "ansible-lint: no argcomplete marker in entry script (no automatic completion)") \
    && rm /tmp/ansible-venv-constraints.txt

# -----------------------------------------------------------------------------
# Azure CLI
# Installed via Microsoft's official apt repository rather than a raw binary.
# Azure CLI is a Python application with many components — the apt package
# handles all dependencies cleanly and is the officially recommended method
# for Ubuntu. This is an exception to the binary-install pattern used by
# other tools in this image.
#
# Telemetry is disabled via environment variable at the end of this block.
# -----------------------------------------------------------------------------
ARG AZURE_CLI_VERSION=2.85.0

RUN curl -fsSL https://packages.microsoft.com/keys/microsoft.asc \
    | gpg --dearmor \
    | tee /etc/apt/keyrings/microsoft.gpg > /dev/null \
    && echo "deb [arch=${TARGETARCH} signed-by=/etc/apt/keyrings/microsoft.gpg] \
    https://packages.microsoft.com/repos/azure-cli/ \
    $(lsb_release -cs) main" \
    | tee /etc/apt/sources.list.d/azure-cli.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
    azure-cli=${AZURE_CLI_VERSION}-1* \
    && rm -rf /var/lib/apt/lists/* \
    && az version
ENV AZURE_CORE_COLLECT_TELEMETRY=false

# -----------------------------------------------------------------------------
# Azure CLI ssh extension
# Adds the `ssh` command group (az ssh vm / az ssh config) out of the box (#11).
# Installed with --system because the image ends as USER vscode: the default
# per-user path (~/.azure/cliextensions) would land in root's home and be
# invisible to the vscode user. --system installs under the CLI's python lib
# path (/opt/az/...), which resolves for every user.
#
# Sits directly after the Azure CLI block it extends — version bumps
# invalidate only from this layer down. An AZURE_CLI_VERSION bump outside the
# extension's declared core range fails the build here; runtime regressions
# within the range are not caught — validate the pair on either bump.
# Pure-Python wheel (deps: oschmod==0.3.12, oras==0.1.30) — no TARGETARCH
# handling needed.
# -----------------------------------------------------------------------------
ARG AZURE_SSH_EXTENSION_VERSION=2.0.9

RUN az extension add \
        --name ssh \
        --version ${AZURE_SSH_EXTENSION_VERSION} \
        --system \
        --yes \
    && az extension show --name ssh --query version --output tsv \
        | grep -qx "${AZURE_SSH_EXTENSION_VERSION}" \
    && az extension show --name ssh --query path --output tsv \
        | grep -q '^/opt/az/' \
    && az ssh vm --help > /dev/null

# -----------------------------------------------------------------------------
# AWS CLI v2
# Installed via AWS's official versioned zip installer.
# AWS CLI uses x86_64/aarch64 naming — does NOT match TARGETARCH directly.
# Remapped inline: amd64 -> x86_64, arm64 -> aarch64.
# -----------------------------------------------------------------------------
ARG AWS_CLI_VERSION=2.34.28

RUN AWS_ARCH=$([ "${TARGETARCH}" = "arm64" ] && echo "aarch64" || echo "x86_64") \
    && curl -fsSL \
    "https://awscli.amazonaws.com/awscli-exe-linux-${AWS_ARCH}-${AWS_CLI_VERSION}.zip" \
    -o /tmp/awscliv2.zip \
    && unzip /tmp/awscliv2.zip -d /tmp \
    && /tmp/aws/install \
        --bin-dir /usr/local/bin \
        --install-dir /usr/local/aws-cli \
    && rm -rf /tmp/awscliv2.zip /tmp/aws \
    && aws --version

# -----------------------------------------------------------------------------
# kubectl
# Installed via official Kubernetes binary release for exact version pinning.
# URL: https://kubernetes.io/docs/tasks/tools/install-kubectl-linux/
# -----------------------------------------------------------------------------
ARG KUBECTL_VERSION=v1.35.3

RUN curl -fsSL \
    "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${TARGETARCH}/kubectl" \
    -o /usr/local/bin/kubectl \
    && chmod +x /usr/local/bin/kubectl \
    && kubectl version --client

# -----------------------------------------------------------------------------
# k9s
# Terminal UI for Kubernetes cluster management. Installed via GitHub release
# binary — no official apt package exists. Pinned for the same reproducibility
# reasons as all other binary tools in this image.
# URL: https://github.com/derailed/k9s
# -----------------------------------------------------------------------------
ARG K9S_VERSION=v0.50.18

RUN curl -fsSL \
    "https://github.com/derailed/k9s/releases/download/${K9S_VERSION}/k9s_Linux_${TARGETARCH}.tar.gz" \
    -o /tmp/k9s.tar.gz \
    && tar -xzf /tmp/k9s.tar.gz -C /usr/local/bin k9s \
    && rm /tmp/k9s.tar.gz \
    && chmod +x /usr/local/bin/k9s \
    && k9s version

# -----------------------------------------------------------------------------
# kubeseal
# Tool used to manage SealedSecrets in a Kubernetes cluster. Installed via
# GitHub release binary — no official apt package exists. 
# URL: https://github.com/bitnami-labs/sealed-secrets
# -----------------------------------------------------------------------------
# The kubeseal version specifically does NOT have the v prefix
ARG KUBESEAL_VERSION=0.36.6

RUN curl -OL "https://github.com/bitnami-labs/sealed-secrets/releases/download/v${KUBESEAL_VERSION}/kubeseal-${KUBESEAL_VERSION}-linux-${TARGETARCH}.tar.gz" \
    && tar -xvzf kubeseal-${KUBESEAL_VERSION}-linux-${TARGETARCH}.tar.gz kubeseal \
    && install -m 755 kubeseal /usr/local/bin/kubeseal \
    && rm kubeseal \
    && rm kubeseal-${KUBESEAL_VERSION}-linux-${TARGETARCH}.tar.gz

# -----------------------------------------------------------------------------
# Helm
# Package manager for Kubernetes.
# Helm uses amd64/arm64 naming — maps directly from TARGETARCH.
# -----------------------------------------------------------------------------
ARG HELM_VERSION=v4.1.4

RUN curl -fsSL \
    "https://get.helm.sh/helm-${HELM_VERSION}-linux-${TARGETARCH}.tar.gz" \
    -o /tmp/helm.tar.gz \
    && tar -xzf /tmp/helm.tar.gz -C /tmp \
    && mv /tmp/linux-${TARGETARCH}/helm /usr/local/bin/helm \
    && rm -rf /tmp/helm.tar.gz /tmp/linux-${TARGETARCH} \
    && chmod +x /usr/local/bin/helm \
    && helm version

# -----------------------------------------------------------------------------
# kubelogin (Azure/kubelogin)
# Kubernetes credential plugin implementing Azure AD authentication.
# Required for authenticating kubectl against AKS clusters using Azure AD /
# OIDC. Note: this is Azure/kubelogin, not int128/kubelogin (which is a
# general OIDC plugin). Uses amd64/arm64 naming — maps directly from TARGETARCH.
# -----------------------------------------------------------------------------
ARG KUBELOGIN_VERSION=v0.2.17

RUN curl -fsSL \
    "https://github.com/Azure/kubelogin/releases/download/${KUBELOGIN_VERSION}/kubelogin-linux-${TARGETARCH}.zip" \
    -o /tmp/kubelogin.zip \
    && unzip /tmp/kubelogin.zip -d /tmp/kubelogin \
    && mv /tmp/kubelogin/bin/linux_${TARGETARCH}/kubelogin /usr/local/bin/kubelogin \
    && rm -rf /tmp/kubelogin.zip /tmp/kubelogin \
    && chmod +x /usr/local/bin/kubelogin \
    && kubelogin --version

# -----------------------------------------------------------------------------
# Kustomize
# Template-free Kubernetes configuration management. Installed as a standalone
# binary to get a newer version than the one bundled inside kubectl, which
# lags behind. Used natively by ArgoCD alongside Helm.
# Kustomize uses amd64/arm64 naming — maps directly from TARGETARCH.
# -----------------------------------------------------------------------------
ARG KUSTOMIZE_VERSION=v5.8.1

RUN curl -fsSL \
    "https://github.com/kubernetes-sigs/kustomize/releases/download/kustomize%2F${KUSTOMIZE_VERSION}/kustomize_${KUSTOMIZE_VERSION}_linux_${TARGETARCH}.tar.gz" \
    -o /tmp/kustomize.tar.gz \
    && tar -xzf /tmp/kustomize.tar.gz -C /usr/local/bin kustomize \
    && rm /tmp/kustomize.tar.gz \
    && chmod +x /usr/local/bin/kustomize \
    && kustomize version

# -----------------------------------------------------------------------------
# ArgoCD CLI
# Command-line interface for ArgoCD, a GitOps continuous delivery tool for 
#Kubernetes. Installed via GitHub release binary — no official apt package exists.
# ArgoCD uses amd64/arm64 naming — maps directly from TARGETARCH.
# -----------------------------------------------------------------------------
ARG ARGOCD_VERSION=v3.3.8

RUN curl -fsSL \
    -o argocd-linux-${TARGETARCH} \
    "https://github.com/argoproj/argo-cd/releases/download/${ARGOCD_VERSION}/argocd-linux-${TARGETARCH}" \
    && install -m 555 argocd-linux-${TARGETARCH} /usr/local/bin/argocd \
    && rm argocd-linux-${TARGETARCH} \
    && argocd version --client

# -----------------------------------------------------------------------------
# Stern
# Multi-pod and container log tailing for Kubernetes. Significantly better
# than 'kubectl logs' for watching logs across multiple pods simultaneously
# during troubleshooting. Supports regex pod/container filtering.
# Stern uses amd64/arm64 naming — maps directly from TARGETARCH.
# -----------------------------------------------------------------------------
# The stern version specifically does NOT have the v prefix
ARG STERN_VERSION=1.33.1

RUN curl -fsSL \
    "https://github.com/stern/stern/releases/download/v${STERN_VERSION}/stern_${STERN_VERSION}_linux_${TARGETARCH}.tar.gz" \
    -o /tmp/stern.tar.gz \
    && tar -xzf /tmp/stern.tar.gz -C /usr/local/bin stern \
    && rm /tmp/stern.tar.gz \
    && chmod +x /usr/local/bin/stern \
    && stern --version

# -----------------------------------------------------------------------------
# Python development tooling
# Installed into the base Python environment so they are available for
# general Python development work independent of Ansible.
# -----------------------------------------------------------------------------
COPY dependencies/python-dev-requirements.txt /tmp/python-dev-requirements.txt
RUN grep -v '^\s*#' /tmp/python-dev-requirements.txt \
    | grep -v '^\s*$' \
    | xargs -I {} pipx install {} \
    && rm /tmp/python-dev-requirements.txt

# -----------------------------------------------------------------------------
# Shell completions
# Written to the system-wide completions directory so they are available to
# all users and all terminal sessions without any per-user configuration.
# This avoids the fragility of writing to ~/.bashrc at build time.
# -----------------------------------------------------------------------------

# -----------------------------------------------------------------------------
# Shell completions — kubectl
# -----------------------------------------------------------------------------
RUN kubectl completion bash > /etc/bash_completion.d/kubectl

# -----------------------------------------------------------------------------
# Shell completions — Terraform
# Exits non-zero if already present, hence || true
# -----------------------------------------------------------------------------
RUN terraform -install-autocomplete || true

# -----------------------------------------------------------------------------
# Shell completions — Terragrunt
# Uses --install-autocomplete (same approach as Terraform). If the command
# writes per-user config rather than system-wide, fall back to the complete -C
# pattern used by Packer and AWS CLI.
# -----------------------------------------------------------------------------
RUN terragrunt --install-autocomplete || true

# -----------------------------------------------------------------------------
# Shell completions — Packer
# Uses complete -C (same approach as AWS CLI) rather than -autocomplete-install
# which only writes to root's shell RC, not system-wide.
# -----------------------------------------------------------------------------
RUN packer_path=$(which packer) \
    && echo "complete -C '${packer_path}' packer" \
        > /etc/bash_completion.d/packer

# -----------------------------------------------------------------------------
# Shell completions — Ansible
# -----------------------------------------------------------------------------
RUN pipx inject ansible argcomplete \
    && activate-global-python-argcomplete --dest=/etc/bash_completion.d

# -----------------------------------------------------------------------------
# Shell completions — Azure CLI
# The apt package automatically installs the completion script to
# /etc/bash_completion.d/ during installation — no additional step needed.
# -----------------------------------------------------------------------------

# -----------------------------------------------------------------------------
# Shell completions — gcloud
# Symlinked from within the SDK directory rather than generated
# -----------------------------------------------------------------------------
RUN ln -s ${CLOUDSDK_ROOT_DIR}/completion.bash.inc /etc/bash_completion.d/gcloud

# -----------------------------------------------------------------------------
# Shell completions — GitHub CLI
# -----------------------------------------------------------------------------
RUN gh completion -s bash > /etc/bash_completion.d/gh

# -----------------------------------------------------------------------------
# Shell completions — AWS CLI
# Uses aws_completer binary rather than a generated script
# -----------------------------------------------------------------------------
RUN aws_completer_path=$(which aws_completer) \
    && echo "complete -C '${aws_completer_path}' aws" \
        > /etc/bash_completion.d/aws

# -----------------------------------------------------------------------------
# Shell completion loading
# Ensures bash-completion is sourced for all interactive shell sessions
# -----------------------------------------------------------------------------
RUN echo '\n# Load bash completions\nif [ -f /usr/share/bash-completion/bash_completion ]; then\n    . /usr/share/bash-completion/bash_completion\nfi' \
    >> /etc/bash.bashrc

# Shell completions — Helm
RUN helm completion bash > /etc/bash_completion.d/helm

# Shell completions — Kustomize
RUN kustomize completion bash > /etc/bash_completion.d/kustomize

# Shell completions — Stern
RUN stern --completion bash > /etc/bash_completion.d/stern

# -----------------------------------------------------------------------------
# Azure Database for PostgreSQL TLS root CAs (#15)
# Bakes the two root CAs Azure Database for PostgreSQL Flexible Server chains
# to into the system trust store at build time. Go clients (e.g. the
# cyrilgdn/postgresql Terraform provider) verify server certificates only
# against the system trust store and never download missing CAs, so
# sslmode = "verify-full" fails with "x509: certificate signed by unknown
# authority" unless these roots are present.
#
# Root CAs only, no intermediates or server certificates: Microsoft rotates
# intermediates and server certs without notice — pinning them breaks on
# rotation. Roots are the stable anchors.
#
# The distro CA package also ships both roots, so update-ca-certificates
# emits "skipping duplicate certificate" warnings during rehash. Those
# warnings are expected — do not "fix" them. The explicit copies guarantee
# both roots stay present regardless of what the base image's CA package
# carries.
#
# Arch-independent: the certs are converted to PEM, so no TARGETARCH
# handling is needed.
#
# The sha256 gates re-execute only when this layer rebuilds — a cached RUN
# does not re-download. The weekly Monday cron build (no cache-from) is the
# vendor-drift tripwire.
#
# Rotation rule: URL + sha256 ARG + the .env.example mirror are edited as
# one unit. Azure rotates roots with dual-signed chains — add the new root
# first, remove the old one only after Azure's retirement date passes.
# The pins are the CCADB-published SHA256 fingerprints (equal to the file
# hash), so the checksum also pins the certificate's identity.
# -----------------------------------------------------------------------------
ARG DIGICERT_GLOBAL_ROOT_G2_SHA256=cb3ccbb76031e5e0138f8dd39a23f9de47ffc35e43c1144cea27d46a5ab1cb5f
ARG MICROSOFT_RSA_ROOT_CA_2017_SHA256=c741f70f4b2a8d88bf2e71c14122ef53ef10eba0cfa5e64cfa20f418853073e0

RUN curl -fsSL https://cacerts.digicert.com/DigiCertGlobalRootG2.crt \
        -o /tmp/az-postgresql-digicert-global-root-g2.der \
    && curl -fsSL \
        "https://www.microsoft.com/pkiops/certs/Microsoft%20RSA%20Root%20Certificate%20Authority%202017.crt" \
        -o /tmp/az-postgresql-microsoft-rsa-root-ca-2017.der \
    && echo "${DIGICERT_GLOBAL_ROOT_G2_SHA256}  /tmp/az-postgresql-digicert-global-root-g2.der" | sha256sum -c \
    && echo "${MICROSOFT_RSA_ROOT_CA_2017_SHA256}  /tmp/az-postgresql-microsoft-rsa-root-ca-2017.der" | sha256sum -c \
    && openssl x509 -inform DER -in /tmp/az-postgresql-digicert-global-root-g2.der \
        -out /usr/local/share/ca-certificates/az-postgresql-digicert-global-root-g2.crt \
    && openssl x509 -inform DER -in /tmp/az-postgresql-microsoft-rsa-root-ca-2017.der \
        -out /usr/local/share/ca-certificates/az-postgresql-microsoft-rsa-root-ca-2017.crt \
    && update-ca-certificates \
    && openssl verify /usr/local/share/ca-certificates/az-postgresql-digicert-global-root-g2.crt \
    && openssl verify /usr/local/share/ca-certificates/az-postgresql-microsoft-rsa-root-ca-2017.crt \
    && rm /tmp/az-postgresql-digicert-global-root-g2.der /tmp/az-postgresql-microsoft-rsa-root-ca-2017.der

# -----------------------------------------------------------------------------
# PostgreSQL 18 client (psql, pg_dump, pg_restore, pg_dumpall, pg_basebackup)
# Installed from the official PGDG apt repository. Ubuntu noble ships only the
# PG16 client, so PG18 requires PGDG — the mariadb-client "no stable
# version-addressable repo" exception does not apply here.
#
# Major-float pin: POSTGRESQL_CLIENT_VERSION carries only the major (18) and
# feeds the package name postgresql-client-${POSTGRESQL_CLIENT_VERSION}. PGDG
# prunes old point releases from its index (3-version retention), so an exact
# point pin breaks the weekly cacheless build within ~two point releases.
# Floating lets the weekly rebuild deliver point/security releases
# automatically; a major bump (18 -> 19) is a deliberate ARG edit.
#
# postgresql-client-common is named explicitly in the install list: Ubuntu's
# installed 257build1 build already satisfies the client-18 dependency floor,
# so an implicit install would silently keep the Ubuntu wrapper. Naming it
# upgrades the wrapper to the PGDG build, keeping the whole PG stack on one
# source. The package also stays in the system-packages layer above —
# removing it there would invalidate every layer below for zero gain.
#
# Readline: psql tab completion is a libreadline built-in — no bash-completion
# step exists or is needed for it.
#
# No GPG fingerprint pin: the key arrives over TLS from postgresql.org — the
# same trust class as the unpinned Microsoft key in the Azure CLI block.
#
# Placed at the tail, after the Azure PostgreSQL TLS CAs block: zero layers
# below to invalidate on introduction, and an ARG bump rebuilds only this
# block.
#
# Weekly-red triage (the weekly cron build is cacheless, so vendor drift lands
# here first):
#   - signature/NO_PUBKEY error at apt-get update -> PGDG key rotation OR a
#     truncated key fetch (the curl | gpg --dearmor | tee pipeline fails one
#     step later than the fetch itself). Retry once, then rotate the key
#     (precedent: PGDG key handling change, 2022-11-11).
#   - "Unable to locate package postgresql-client-18" -> the suite was
#     decommissioned or the major dropped from noble-pgdg.
#   - any OTHER repo's fetch error -> co-hosted azure-cli.list / Ubuntu mirror
#     outage refreshed by this block's full apt-get update — not a PGDG
#     problem.
#
# Removal history as recurrence defense: PR #7 (commit 17bf1ec) added this
# block CI-green; commit 98758e0 removed it in error the same day
# (2026-04-27). This block restores it.
# -----------------------------------------------------------------------------
ARG POSTGRESQL_CLIENT_VERSION=18

RUN mkdir -p /etc/apt/keyrings \
    && curl -fsSL https://www.postgresql.org/media/keys/ACCC4CF8.asc \
    | gpg --dearmor \
    | tee /etc/apt/keyrings/postgresql.gpg > /dev/null \
    && printf 'Types: deb\nURIs: https://apt.postgresql.org/pub/repos/apt\nSuites: noble-pgdg\nComponents: main\nArchitectures: %s\nSigned-By: /etc/apt/keyrings/postgresql.gpg\n' "${TARGETARCH}" \
    | tee /etc/apt/sources.list.d/pgdg.sources \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
    postgresql-client-${POSTGRESQL_CLIENT_VERSION} \
    postgresql-client-common \
    && psql --version | grep "psql (PostgreSQL) ${POSTGRESQL_CLIENT_VERSION}\." \
    && pg_dump --version \
    && pg_restore --version \
    && rm -f /etc/apt/sources.list.d/pgdg.sources /etc/apt/keyrings/postgresql.gpg \
    && rm -rf /var/lib/apt/lists/*

# -----------------------------------------------------------------------------
# PowerShell PSReadLine history directory
# Pre-creates the PSReadLine history directory so the first `pwsh` launch never
# mkdirs it at runtime. Root cause (Issue #18): /home/vscode is mode 750 owned
# vscode:vscode and .local does not exist at build time, so PSReadLine must
# create the entire ~/.local/share/powershell/PSReadLine chain on first launch.
# Runtime failure mode: a root-owned .local appearing after the build
# (devcontainer host integration) makes the default history path unwritable —
# "Access to the path '/home/vscode/.local/share' is denied". Ownership, not
# just existence, is the point, so an in-RUN assertion fails the build if the
# directory is not owned by vscode.
# The residual case (root-owned .local appearing post-build) is covered by the
# script-level history fallback baked in the next block - but only in sessions
# that dot-source that script; non-opt-in containers keep the error (Issue #18).
# -----------------------------------------------------------------------------
RUN mkdir -p /home/vscode/.local/share/powershell/PSReadLine \
    && chown -R vscode:vscode /home/vscode/.local \
    && [ "$(stat -c '%U' /home/vscode/.local/share/powershell/PSReadLine)" = "vscode" ]

# -----------------------------------------------------------------------------
# PowerShell git prompt script (Issue #18)
# First-party, dependency-free prompt function: `PS <path>` with a blue path,
# bold-red (branch) on a branch, (short-SHA) on detached HEAD, nothing outside
# a work tree. Baked to a stable system path and NOT put on PATH — consumers
# dot-source it from $PROFILE via postCreateCommand (see README), it is never
# executed. Also carries the silent PSReadLine history fallback for the
# residual root-owned-.local case left open by the block above. chmod keeps
# the file world-readable regardless of build-context file modes; the grep
# asserts the baked file is the prompt script, not an empty/failed COPY.
# -----------------------------------------------------------------------------
COPY dependencies/ps_git_prompt.ps1 /usr/local/share/powershell/
RUN chmod 0644 /usr/local/share/powershell/ps_git_prompt.ps1 \
    && [ "$(stat -c '%a' /usr/local/share/powershell/ps_git_prompt.ps1)" = "644" ] \
    && grep -q '^function prompt' /usr/local/share/powershell/ps_git_prompt.ps1

# -----------------------------------------------------------------------------
# Bitwarden CLI (bw)
# Secrets-management CLI; prerequisite for the future Ansible bitwarden lookup.
# The binary installs as /usr/local/bin/bw.real — the first-party flock
# wrapper in the next block installs /usr/local/bin/bw on top of it. All
# build-time checks in THIS block run against bw.real directly (the wrapper
# layer does not exist yet here).
# First fully-unpinned tool in the image — an explicit user decision: no
# version ARG and no .env.example mirror entry (the Version mirror invariant
# ties entries to ARGs). Accepted trade-offs: versioned image tags stop being
# byte-reproducible, and the weekly rebuild adopts whatever upstream
# published, unreviewed.
#
# Resolution (one unauthenticated GitHub API call per platform): GET
# /repos/bitwarden/clients/releases?per_page=30 is newest-first with calver
# tags cli-vYYYY.M.P; python3 takes the FIRST ^cli-v entry published at least
# 24 hours before the build and reads tag, per-arch asset URL and sha256
# digest from that one response. /releases/latest is NOT usable — the
# bitwarden/clients monorepo shares one release stream with the desktop and
# browser clients. The 24h age floor keeps brand-new releases out long enough
# for community scrutiny (shaped by the April 2026 npm-channel compromise of
# @bitwarden/cli, live ~90 minutes). The resolver runs under python3 -I:
# the API payload is untrusted input.
#
# Cache semantics: "latest at each cacheless build" — the weekly Monday cron,
# workflow_dispatch default and --no-cache re-resolve. PR and semver-tag
# builds read the GHA layer cache and reuse the resolved bw layer, so a
# versioned tag can ship cache-stale bw — disclosed and user-accepted.
#
# Variant: bw-bit-* — the vendor's default distribution build (what
# bitwarden.com/download serves), including non-OSS features (device
# approval) that bw-oss-* lacks. Rejected channels: the archived
# bitwarden/cli repo (frozen 2022), npm (needs Node >= 22, which the image
# does not ship, and the April 2026 compromised channel), Snap (amd64-only).
#
# Integrity disclosure: the sha256 gate uses the per-asset `digest` field of
# the same API response that names the asset — same-host trust, the same
# class as the terragrunt/packer SHA256SUMS gates. It catches corruption and
# drift, not a full-host compromise: integrity, not provenance. A missing or
# malformed digest fails the build closed.
#
# Dual-arch: each platform resolves independently (amd64 -> unsuffixed asset,
# arm64 -> -arm64 asset). Same release in practice; a release publishing
# between the two platform resolutions can land different bw versions in one
# multi-arch manifest (best-effort — minutes-wide window against a roughly
# monthly cadence).
#
# Weekly-red triage (the weekly cron build is cacheless, so upstream drift
# lands here first; every signature below is identifiable from the log):
#   - BW_RATE_LIMIT     -> GitHub API non-200 (403 = unauthenticated 60 req/h
#                         per runner IP exhausted). Retry once; recurring ->
#                         authenticated CI-side resolution is the documented
#                         escape hatch.
#   - BW_ASSET_RENAME   -> asset family renamed upstream (precedent:
#                         cli-v2026.11.0 renamed bw-linux- -> bw-bit-linux-,
#                         with an upstream warning that download scripts
#                         break). Recovery is a one-block regex edit in this
#                         RUN.
#   - BW_NO_ARCH_ASSET  -> family present but this arch's asset missing
#                         (vendor regression; upstream docs still point arm64
#                         at npm).
#   - BW_SHA_MISMATCH   -> downloaded bytes fail the API-published digest.
#   Secondary and also loud: BW_NO_RELEASE (nothing in the newest 30 clears
#   the 24h floor), BW_DIGEST_ABSENT (digest missing/malformed — fail
#   closed), BW_VERSION_MISMATCH (upstream print format changed).
#
# Near-tail placement: only the first-party bw concurrency-wrapper and
# bw-login helper blocks and the final ownership / USER vscode instruction
# sit below, so a rename-recovery emergency edit invalidates at most the
# thin helper COPY+RUN layers beneath it. BW_NOINTERACTION=true prefixes
# every bw call so a prompt can never hang the build. No shell completion
# ships (scoped out by decision).
# -----------------------------------------------------------------------------
RUN BW_API_JSON=/tmp/bw-releases.json BW_RESOLVER=/tmp/bw-resolve.py BW_ENV=/tmp/bw.env BW_ZIP=/tmp/bw.zip BW_BIN=/tmp/bw.bin \
    && HTTP_CODE=$(curl -sS \
        -H "Accept: application/vnd.github+json" \
        -o "${BW_API_JSON}" \
        -w '%{http_code}' \
        "https://api.github.com/repos/bitwarden/clients/releases?per_page=30") \
    && if [ "${HTTP_CODE}" != "200" ]; then \
        echo "BW_RATE_LIMIT: GitHub API returned HTTP ${HTTP_CODE} (403 = unauthenticated rate limit: 60 req/h per runner IP; any other code = API or network outage). Retry once; recurring failures -> authenticated CI-side resolution escape hatch"; \
        exit 1; \
    fi \
    && printf '%s\n' \
        'import json, re, shlex, sys' \
        'from datetime import datetime, timedelta, timezone' \
        '' \
        'json_path, arch, env_path = sys.argv[1], sys.argv[2], sys.argv[3]' \
        'suffix = "-arm64" if arch == "arm64" else ""' \
        'asset_re = re.compile(r"^bw-bit-linux" + re.escape(suffix) + r"-\d+\.\d+\.\d+\.zip$")' \
        'floor = (datetime.now(timezone.utc) - timedelta(hours=24)).strftime("%Y-%m-%dT%H:%M:%S")' \
        'with open(json_path) as fh:' \
        '    releases = json.load(fh)' \
        'if not isinstance(releases, list):' \
        '    sys.exit("BW_RESOLVE_BAD_JSON: GitHub API response is not a release list")' \
        'skipped = []' \
        'for rel in releases:' \
        '    tag = rel.get("tag_name", "")' \
        '    if not re.match(r"^cli-v", tag):' \
        '        continue' \
        '    published = str(rel.get("published_at", ""))[:19]' \
        '    if published > floor:' \
        '        skipped.append(tag + " (published " + published + "Z)")' \
        '        continue' \
        '    assets = [a for a in (rel.get("assets") or []) if asset_re.match(a.get("name", ""))]' \
        '    if not assets:' \
        '        family = [a for a in (rel.get("assets") or []) if str(a.get("name", "")).startswith("bw-bit-linux")]' \
        '        if not family:' \
        '            sys.exit("BW_ASSET_RENAME: no bw-bit-linux-* asset on " + tag + " - asset family renamed upstream, update the regex in this RUN (precedent: cli-v2026.11.0 renamed bw-linux- to bw-bit-linux-)")' \
        '        sys.exit("BW_NO_ARCH_ASSET: bw-bit-linux assets exist on " + tag + " but none matches " + asset_re.pattern + " (vendor dropped this arch? upstream docs point arm64 at npm)")' \
        '    digest = assets[0].get("digest", "")' \
        '    if not re.match(r"^sha256:[0-9a-f]{64}$", digest):' \
        '        sys.exit("BW_DIGEST_ABSENT: assets[].digest missing or malformed on " + tag + " - failing closed, nothing installed")' \
        '    with open(env_path, "w") as fh:' \
        '        fh.write("export BW_TAG=" + shlex.quote(tag) + "\n")' \
        '        fh.write("export BW_VERSION=" + shlex.quote(tag[5:]) + "\n")' \
        '        fh.write("export BW_ASSET_URL=" + shlex.quote(assets[0]["browser_download_url"]) + "\n")' \
        '        fh.write("export BW_SHA256=" + shlex.quote(digest.split(":", 1)[1]) + "\n")' \
        '    print("BW_RESOLVE_OK: selected " + tag + " (published " + published + "Z)", file=sys.stderr)' \
        '    if skipped:' \
        '        print("BW_SKIPPED_TOO_YOUNG: below the 24h age floor: " + ", ".join(skipped), file=sys.stderr)' \
        '    sys.exit(0)' \
        'sys.exit("BW_NO_RELEASE: no cli-v release at least 24h old within the newest 30 (skipped as too young: " + (", ".join(skipped) if skipped else "none seen") + ")")' \
        > "${BW_RESOLVER}" \
    && python3 -I "${BW_RESOLVER}" "${BW_API_JSON}" "${TARGETARCH}" "${BW_ENV}" \
    && . "${BW_ENV}" \
    && curl -fsSL "${BW_ASSET_URL}" -o "${BW_ZIP}" \
    && if ! echo "${BW_SHA256}  ${BW_ZIP}" | sha256sum -c; then \
        echo "BW_SHA_MISMATCH: downloaded bytes fail the API-published sha256 digest for ${BW_TAG} (corruption or upstream drift)"; \
        exit 1; \
    fi \
    && unzip -p "${BW_ZIP}" bw > "${BW_BIN}" \
    && install -m 755 "${BW_BIN}" /usr/local/bin/bw.real \
    && BW_GOT=$(BW_NOINTERACTION=true bw.real --version) \
    && if [ "${BW_GOT}" != "${BW_VERSION}" ]; then \
        echo "BW_VERSION_MISMATCH: bw --version printed [${BW_GOT}], expected [${BW_VERSION}] (upstream print format changed)"; \
        exit 1; \
    fi \
    && BW_NOINTERACTION=true bw.real status > /dev/null \
    && rm -f "${BW_API_JSON}" "${BW_RESOLVER}" "${BW_ENV}" "${BW_ZIP}" "${BW_BIN}" \
    && echo "Bitwarden CLI installed: ${BW_TAG} (${BW_VERSION})"

# -----------------------------------------------------------------------------
# Bitwarden CLI concurrency wrapper (bw -> bw.real)
# /usr/local/bin/bw is a first-party flock(1) wrapper; the real binary the
# resolver block above installed lives at /usr/local/bin/bw.real. Every
# invocation takes an exclusive lock before exec'ing the real binary
# because bw's lowdb data.json has no reliable inter-process locking:
# concurrent invocations collide ("Malformed JSON ... Unterminated" on a
# torn read), and bw's recovery path purges auth state to bootstrap —
# every later command then reports "Vault locked", masquerading as a
# session problem. Upstream: bitwarden/clients#2735 (open since Sep 2021;
# reproduced on 2026.11.1 even after PM-45308's partial synchronous-lock
# work shipped in 2026.11.0). Real-world trigger here: the
# community.general.bitwarden Ansible lookup spawns one bw subprocess per
# lookup (~400 per playbook run, overlapping waves).
#
# Wrapper mechanics (full rationale in dependencies/bw.sh):
#   - lock lives in a private owner-checked dir — $HOME/.cache/bw, mode
#     0700, a FIXED location so all callers of one uid+HOME share one
#     lock file (an XDG_RUNTIME_DIR preference would split systemd
#     sessions from cron against the same vault) — not /tmp: predictable
#     /tmp paths let another local UID precreate or symlink the lock
#     file (local DoS).
#   - `bw serve` bypasses the lock, detected as the first non-option
#     argument after global options (`--nointeraction serve` counts) — a
#     long-lived daemon would hold the mutex forever.
#   - invocations bw will read stdin from (encode always; create/edit
#     without a payload positional; never `create attachment`) drain
#     stdin BEFORE taking the lock and replay it after — a lock holder
#     waiting for pipe EOF from an upstream bw stage queued on the same
#     lock would deadlock (`... | bw encode | bw create ...`), while a
#     blind drain would steal input from read loops and hang attachment
#     on open pipes.
#   - /usr/local/bin/bw.real is the unwrapped escape hatch.
# First-party script class (no version ARG, no .env.example mirror), same
# as ps_git_prompt.ps1 and the bw-login helpers.
# Validation fails the build closed: bash -n, shebang grep, flock(1) and
# timeout(1) present, wrapper output identical to bw.real, a live
# exclusion proof (a wrapped call must TIME OUT while a background holder
# owns the lock — proving mutual exclusion, not just output identity),
# and a 6-way concurrent burst that must all return the same version. The
# RUN opens with `set -e` so the `;`-separated holder-launch statement
# cannot swallow a failure of the checks that follow it.
# -----------------------------------------------------------------------------
COPY dependencies/bw.sh /tmp/bw-wrapper/
RUN set -e \
    && install -m 755 /tmp/bw-wrapper/bw.sh /usr/local/bin/bw \
    && rm -rf /tmp/bw-wrapper \
    && bash -n /usr/local/bin/bw \
    && grep -q '^#!/usr/bin/env bash' /usr/local/bin/bw \
    && command -v flock \
    && command -v timeout \
    && BW_VIA_WRAPPER=$(BW_NOINTERACTION=true bw --version) \
    && BW_VIA_REAL=$(BW_NOINTERACTION=true bw.real --version) \
    && if [ "${BW_VIA_WRAPPER}" != "${BW_VIA_REAL}" ]; then \
        echo "BW_WRAPPER_MISMATCH: wrapper printed [${BW_VIA_WRAPPER}], bw.real printed [${BW_VIA_REAL}]"; \
        exit 1; \
    fi \
    && BW_LOCK_DIR="${HOME}/.cache/bw" \
    && mkdir -p -m 700 "${BW_LOCK_DIR}" \
    && { flock "${BW_LOCK_DIR}/lock" sleep 12 & } ; \
    BW_HOLDER=$! \
    && sleep 1 \
    && if timeout 6 bw --version > /dev/null 2>&1; then \
        echo "BW_WRAPPER_EXCLUSION_FAILED: wrapped call completed while another process held the lock — serialization is broken"; \
        kill "${BW_HOLDER}" 2>/dev/null || true; \
        exit 1; \
    fi \
    && wait "${BW_HOLDER}" \
    && for i in 1 2 3 4 5 6; do BW_NOINTERACTION=true bw --version > "/tmp/bw-burst.$i" 2>&1 & done \
    && wait \
    && BW_BURST_OK=0 \
    && for i in 1 2 3 4 5 6; do \
        if [ "$(cat "/tmp/bw-burst.$i")" = "${BW_VIA_REAL}" ]; then BW_BURST_OK=$((BW_BURST_OK+1)); fi; \
    done \
    && if [ "${BW_BURST_OK}" != "6" ]; then \
        echo "BW_WRAPPER_BURST_FAILED: ${BW_BURST_OK}/6 concurrent wrapper calls produced the expected version — serialization is broken"; \
        exit 1; \
    fi \
    && rm -f /tmp/bw-burst.* \
    && echo "bw concurrency wrapper installed: bw -> $(readlink -f /usr/local/bin/bw.real) (${BW_VIA_REAL}); lock ${BW_LOCK_DIR}/lock; exclusion + burst gates passed"

# -----------------------------------------------------------------------------
# Bitwarden login helpers (bw-login)
# First-party convenience wrappers for the login + unlock + session dance the
# README documents for `bw`: check `bw status`, run `bw login` interactively
# if unauthenticated, unlock, and hand the session key to the calling shell.
#   - dependencies/bw-login.sh -> /usr/local/bin/bw-login (mode 0755).
#     Invoked as `eval "$(bw-login)"`: a child process cannot export into
#     its parent shell, so stdout carries only `export BW_SESSION='<key>'`
#     (single-quoted; the session key is base64, no quote characters) and
#     every human-facing note goes to stderr.
#   - dependencies/bw-login.ps1 -> /usr/local/share/powershell/bw-login.ps1
#     (mode 0644, the ps_git_prompt.ps1 location), dot-sourced as
#     `. /usr/local/share/powershell/bw-login.ps1` so $env:BW_SESSION is set
#     in the calling session.
# No version ARG and no .env.example mirror entry: first-party script class,
# same as ps_git_prompt.ps1. FIDO2-only 2FA users keep the manual
# `bw login --apikey` path (see README) — the interactive API-key prompts
# don't compose inside a generic login flow. Validation fails the build
# closed: `bash -n` syntax check and shebang grep on the bash script, a
# PowerShell parse check (scriptblock creation — parses without executing)
# on the ps1; pwsh is installed earlier in this file. Scripts stage under
# /tmp and are removed in the same RUN, matching the bw block's temp
# artifact hygiene so the layer ships only the two installed files.
# -----------------------------------------------------------------------------
COPY dependencies/bw-login.sh dependencies/bw-login.ps1 /tmp/bw-login/
RUN install -m 755 /tmp/bw-login/bw-login.sh /usr/local/bin/bw-login \
    && install -m 0644 /tmp/bw-login/bw-login.ps1 /usr/local/share/powershell/bw-login.ps1 \
    && rm -rf /tmp/bw-login \
    && [ "$(stat -c '%a' /usr/local/bin/bw-login)" = "755" ] \
    && [ "$(stat -c '%a' /usr/local/share/powershell/bw-login.ps1)" = "644" ] \
    && bash -n /usr/local/bin/bw-login \
    && grep -q '^#!/usr/bin/env bash' /usr/local/bin/bw-login \
    && pwsh -NoProfile -Command "[scriptblock]::Create((Get-Content -Raw '/usr/local/share/powershell/bw-login.ps1')) > \$null"

# -----------------------------------------------------------------------------
# Final ownership and user setup
# The base image creates a non-root 'vscode' user. We ensure the pipx bin
# directory (set to /usr/local/bin) and completion files are accessible.
# VS Code Dev Containers will connect as this user.
# -----------------------------------------------------------------------------
USER vscode
