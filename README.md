# workstation-bootstrap

Alan의 개발 환경(터미널, dotfile, AI 에이전트 설정)을 **새 랩탑(macOS/Ubuntu)이나 클러스터 계정(PACE 등, root 없음)**에 그대로 재현하기 위한 **workstation bootstrap repo**입니다. 첫 경험은 `oh-my-zsh`처럼 단순해야 하므로, 사용자는 `./install.sh`만 실행하고 host class/tier/audit/apply 여부는 터미널 인터페이스에서 고릅니다.

> Linux 범위: 랩탑은 **Ubuntu 24.04 LTS 계열**, 클러스터는 배포판과 무관한 **rootless 경로**(sudo/Homebrew 없이 `~/.local/bin`에 고정 버전 바이너리)입니다. Fedora/Arch/Nix 랩탑은 보류합니다.
>
> 설계와 결정 기록: `docs/environment-architecture.md` · 에이전트 파일 소유권: `docs/agent-environment.md`

## 가장 빠른 시작

새 컴퓨터(macOS, Ubuntu, 클러스터 계정)에서 한 줄:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/AlanSynn/terminal/main/get.sh)"
```

`get.sh`는 이 공개 repo를 `~/Workspace/terminal`(클러스터는 `~/terminal`)에 받고 `./install.sh` 메뉴를 엽니다. 기본 동작은 미리보기입니다. 실행할 커밋 SHA를 먼저 출력하고, `WB_REF=<태그>`로 버전을, `WB_DIR`로 위치를 바꿀 수 있습니다. 이미 받아 둔 checkout에서는:

```bash
./install.sh
# or, if just is already installed:
just
```

`install.sh`의 원칙:

- 설치 선택지는 커맨드라인 파라미터가 아니라 **번호 선택 메뉴(드롭다운 같은 TTY 인터페이스)**로 고릅니다.
- Enter를 누르면 안전한 기본값으로 진행합니다.
- 기본 action은 **preview/dry-run**입니다.
- preview가 성공하면 TTY에서 같은 선택값으로 바로 apply를 이어갈지 물어봅니다.
- 실행마다 `run id`, `Planned flow`, `[FLOW 1/3]` 같은 단계 표시가 나와서 어디까지 왔는지 추적할 수 있습니다.
- 실제 적용은 메뉴에서 `apply`를 고른 뒤 `APPLY`를 직접 입력해야 합니다.
- 자동화/CI/디버깅이 필요할 때만 하위 엔진인 `bootstrap.sh`를 직접 호출합니다.
- `just`만 실행해도 같은 `install.sh` 인터페이스가 열립니다. recipe 목록은 `just list`로 봅니다.

메뉴 흐름:

1. **Host class** — `laptop-mac`, `laptop-ubuntu`, `cluster` (자동 감지값이 기본)
2. **Install tier** — `minimal`, `cli`, `full`, `ci`
3. **Preflight audit** — `standard`, `full`, `none`
4. **Action** — `preview`, `apply`, `plan only`, `quit`

일반적인 선택:

| 원하는 결과 | 메뉴에서 고를 값 |
| --- | --- |
| 무엇이 실행될지만 확인 | `laptop-mac` → `cli` → `standard` → `plan only` |
| 터미널/CLI/에이전트 환경 안전 preview | `laptop-mac` → `cli` → `standard` → `preview` |
| 최소 dotfile/base tool 적용 | (감지값) → `minimal` → `standard` → `apply` |
| Mac 전체 GUI/MAS/VS Code까지 preview | `laptop-mac` → `full` → `full` → `preview` |
| 클러스터 계정 (PACE 등) | `cluster` → `cli` → `standard` → `preview` 후 `apply` |
| CI/container 검증 | (감지값) → `ci` → `none` 또는 `standard` → `preview` |

## 실행 흐름 추적

메뉴 선택이 끝나면 installer가 먼저 선택 요약과 planned flow를 출력합니다.

```text
Selected plan
-------------
host:     laptop-mac
tier:     cli
audit:    standard
action:   dry-run

Planned flow
------------
run id:   20260602T201511Z-12345
1. selection       complete; hostclass=laptop-mac tier=cli audit=standard action=dry-run
2. preflight       secret scan + private risk audit
3. bootstrap       preview bootstrap for laptop-mac/cli
4. finish          final status and next-step signal
```

실제로 실행되는 동안에는 wrapper 단계가 이렇게 표시됩니다.

```text
[FLOW 1/3] preflight audits: standard
[FLOW 2/3] bootstrap engine: hostclass=laptop-mac tier=cli action=dry-run
[FLOW 3/3] installer complete: run id 20260602T201511Z-12345
```

이 흐름은 영구 로그 파일을 기본 생성하지 않고 화면에만 보여줍니다. 자세한 dry-run 출력은 그대로 `bootstrap.sh` 단계 로그에서 확인합니다.

## 설치 선택지

### Host class

| Host class | 의미 |
| --- | --- |
| `laptop-mac` | macOS 랩탑. Homebrew, zsh + oh-my-zsh + starship, Ghostty, `full` tier에서 GUI/MAS. |
| `laptop-ubuntu` | Ubuntu 랩탑. apt + Linuxbrew, zsh. `/etc/os-release`가 Ubuntu일 때만 진행. |
| `cluster` | root 없는 HPC 계정. sudo/Homebrew를 쓰지 않고, 고정 버전(chezmoi/starship/uv)을 체크섬 검증 후 `~/.local/bin`에 설치. 로그인 셸은 bash 유지. PACE는 `site=pace-phoenix` overlay(scratch 캐시 링크, PACE tmux 단축키). |

호스트별 차이(tmux 단축키/status, 세션 플러그인, Orca 유무, 클립보드)는 `.chezmoidata/hostclasses.yaml`에 있고, 각 호스트의 현재 동작을 그대로 보존합니다. 감지값은 `chezmoi init` 때 한 번 확인한 뒤 `~/.config/chezmoi/chezmoi.toml`에 저장됩니다.

### Tier

| Tier | 포함 범위 |
| --- | --- |
| `minimal` | native prerequisites, Homebrew/Linuxbrew, common packages, chezmoi dotfiles, verify |
| `cli` | `minimal` + npm/bun/uv/cargo language tools. **추천 기본값** |
| `full` | `cli` + macOS GUI casks, MAS apps, VS Code extensions, OS defaults |
| `ci` | dry-run/container 검증 친화 경로 |

### Audit level

| Audit | 실행 내용 |
| --- | --- |
| `none` | installer preflight audit 생략 |
| `standard` | `scripts/verify-no-secrets.sh` + `just private-risk-audit`. 기본값 |
| `full` | standard + `just public-audit` |

## 설치가 실제로 하는 일

`install.sh`는 첫 실행 UX wrapper입니다. 실제 작업은 계속 `bootstrap.sh`가 수행합니다.

1. 선택한 preflight audit 실행
2. `scripts/doctor.sh`
3. 랩탑: macOS CLT 또는 Ubuntu apt prerequisites → Homebrew/Linuxbrew → tier별 package manifest (`brew bundle --no-upgrade`) → `cli/full/ci`에서 language tools → `full`에서 VS Code extensions
   클러스터: `scripts/install-userland.sh` (고정 버전 + sha256 검증, sudo/brew 없음)
4. `cli/full`에서 빠진 에이전트 CLI 설치 (`packages/agent-clis.txt`, 벤더 rootless installer; 클러스터는 버전 고정)
5. 랩탑: 비공개 계층을 GitHub 인증으로 받음 (`scripts/private-layer.sh pull`; 인증이 아직 없으면 경고만 하고 계속)
6. 랩탑: `~/.zshenv`의 평문 비밀값을 `~/.config/secrets/env`(0600)로 이동 (`scripts/secrets.sh migrate`)
7. chezmoi diff(비밀값 형태는 `<redacted>` 처리) 또는 `chezmoi init` + apply → 이어서 에이전트 레이어(coresearch host install, 비공개 계층에 적힌 비공개 repo의 skill)
8. macOS/Linux defaults
9. `scripts/verify-new-machine.sh`

고급 자동화나 테스트에서는 엔진을 직접 호출할 수 있습니다. 단, 새 컴퓨터에서 사람이 쓰는 기본 경로는 항상 `./install.sh`입니다.

```bash
./bootstrap.sh --dry-run --hostclass laptop-mac --tier cli
./bootstrap.sh --hostclass cluster --tier cli   # rootless cluster account
```

### Homebrew Bundle 메모

`homebrew/bundle` tap은 더 이상 필요하지 않습니다. `brew bundle` 자체는 Homebrew 내장 명령이므로 Brewfile에는 deprecated tap을 넣지 않습니다. bootstrap은 새 컴퓨터에 빠진 항목을 설치하되, 기존 머신에서 오래 걸리는 전체 upgrade로 보이지 않도록 `--no-upgrade` 경로를 사용합니다.

### Chezmoi만 빠르게 적용

이미 `chezmoi`가 설치되어 있고 이 repo를 clone한 상태라면 dotfile만 바로 확인/적용할 수 있습니다.

```bash
just chezmoi-diff
just chezmoi-apply
# verification hook까지 같이 실행하려면:
just chezmoi-apply-verify
# 외부 archive 전체 diff까지 보고 싶으면:
just chezmoi-diff-full
```

installer preview는 Oh My Zsh 같은 큰 external archive 내용을 제외하고, diff가 길면 첫 240줄만 보여준 뒤 전체 diff 파일 위치를 출력해 멈춘 것처럼 보이지 않게 합니다. 새 머신의 기본 경로는 여전히 `./install.sh`입니다. 이 wrapper가 Homebrew PATH를 다시 로드한 뒤 `chezmoi diff/apply`까지 이어서 실행합니다.

## Terminal parity

현재 Mac(2026-11 기준)이 source of truth입니다. 2026-05에 가져온 옛 dotfile은 `legacy/`로 옮겼습니다(삭제하지 않음, 근거는 `legacy/README.md`).

- 셸: `private_dot_config/shell/env.sh.tmpl`(zsh·bash 공용, 무출력, PATH 순서), `interactive.sh`(공용 alias, `ccv`), `dot_zshrc.tmpl`, `dot_zprofile.tmpl`, `private_dot_zshenv`, 클러스터용 `dot_bashrc.tmpl`/`dot_bash_profile`/`cache-ensure.sh`/`ssh-agent.sh`
- 테마(Catppuccin Latte): `dot_tmux.conf.tmpl`(Mac·PACE 통합 템플릿), `dot_vimrc` + `private_dot_config/nvim/init.vim`, `private_dot_config/starship.toml`, `private_dot_config/ghostty/`
- git/SSH/GPG: `dot_gitconfig.tmpl`(서명 키가 있을 때만 SSH 커밋 서명), `private_dot_ssh/...`, `private_dot_gnupg/gpg-agent.conf.tmpl`
- 에이전트: `dot_claude/`, `dot_codex/`, `dot_pi/`, `private_dot_config/opencode/`, `private_dot_config/coresearch/skills.json.tmpl`, `dot_ccv*.sh` — 소유권 표는 `docs/agent-environment.md`

tmux 플러그인과 Catppuccin vim은 `.chezmoiexternal.toml.tmpl`에 commit으로 고정되어 있고(`.chezmoidata/pins.yaml`), oh-my-zsh는 Mac처럼 git checkout으로 받아 자체 업데이트에 맡깁니다.

확인:

```bash
just terminal-parity        # 현재 Mac 홈과 repo 비교
just render-matrix          # 빈 HOME에 호스트 클래스별로 적용해 보는 수용 테스트
just drift                  # chezmoi가 바꿀 파일 목록(값 없이)
```

## 공개 repo와 비공개 정보

이 repo는 공개입니다. 공개하면 안 되는 것은 성격에 따라 둘로 나눠 **아예 이 repo 밖에** 둡니다 (암호화해서 넣지도 않습니다).

| 무엇 | 어디 | 받는 방법 |
| --- | --- | --- |
| 비밀값 (API 키, 토큰) | 1Password → `~/.config/secrets/env` (0600) | `just secrets-pull` (1Password), 클러스터는 랩탑에서 `just secrets-push HOST` |
| 개인 메타데이터 (ssh 호스트·사용자·주소, 에이전트 신뢰 범위 문구, 비공개 repo 목록, `op://` 참조) | 비공개 repo `AlanSynn/terminal-private` → `~/.config/terminal-private` (0700) | 랩탑: GitHub 인증 후 `just private`. 클러스터: 랩탑에서 `just private-push HOST` (`data.json`만, 클러스터에는 GitHub 자격 증명 없음) |

비공개 계층이 없어도 모든 것이 동작합니다. ssh `Include`는 아무것도 읽지 않고, 템플릿은 공개 기본값을 씁니다. 나중에 비공개 계층이 들어오면 다음 `chezmoi apply`에서 채워집니다.

```bash
just private                # 비공개 계층 clone 또는 fast-forward (gh 로그인 또는 GitHub SSH 키)
just private-status         # 위치와 파일 이름만
just private-push my-cluster   # 클러스터로 data.json만 복사
just public-boundary        # 비공개 계층의 값이 이 공개 repo에 들어왔는지 검사 (just verify에 포함)

just secrets-status         # 이름과 권한만 표시 (값은 절대 출력하지 않음)
just secrets-migrate        # ~/.zshenv 평문 export와 pi mcp.json의 키를 옮김 (백업 0600)
just secrets-pull           # 비공개 계층의 secrets.refs(op:// 참조)로 1Password에서 채움
just secrets-push my-cluster   # 클러스터로 복사 (umask 077; ssh 별칭)
```

### 1Password로 새 랩탑 열기

1Password 앱에서 한 번만 Settings → Developer → **Integrate with 1Password CLI**와 **Use the SSH agent**를 켜면, 1Password 로그인 하나로 나머지가 열립니다.

```bash
just op-status              # CLI 연동, SSH agent, GitHub 키, 비밀값 참조 상태
just op-github-key          # GitHub SSH 키를 1Password 안에 생성(한 번)하고 GitHub에 등록 (gh scope admin:public_key 필요)
just op-store-secrets       # 비밀값(~/.config/secrets/env, 이전 단계면 ~/.zshenv)을 1Password Personal 볼트 항목으로 저장하고 op:// 참조를 비공개 계층에 기록
```

새 랩탑 순서: 한 줄 설치 → 1Password 앱 로그인(위 두 설정) → `just op-github-key` (공개 키 파일만 씀) → `just private` → `just secrets-pull` → `chezmoi apply`.

## 클러스터 계정

```bash
# 1) 랩탑에서: 비밀값과 비공개 계층(data.json)을 클러스터로 (선택)
just secrets-push my-cluster
just private-push my-cluster
# 2) 클러스터에서: 한 줄 설치 (Host class = cluster)
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/AlanSynn/terminal/main/get.sh)"
```

클러스터에는 GitHub 자격 증명을 두지 않습니다. 이 repo는 공개라 인증 없이 받고, 비공개 부분은 랩탑에서 밀어 넣습니다.

클러스터 경로는 sudo와 Homebrew를 쓰지 않습니다. 홈 디렉토리 용량 때문에 `~/.local`, `~/.vim`, `~/.pi` 같은 디렉토리가 다른 저장소로 심볼릭 링크돼 있으면, chezmoi는 그 아래를 건드리지 않습니다. chezmoi가 링크를 실제 디렉토리로 바꿔 버리는 것을 막기 위해서입니다.

## 안전장치와 중단 조건

최소 적용 전 확인:

```bash
scripts/verify-no-secrets.sh
just private-risk-audit
./bootstrap.sh --dry-run --tier cli
chezmoi diff --source .
```

멈춰야 하는 경우:

- secret scan 실패
- `chezmoi diff --source .`에 Keychain/browser session/token/cache/private key가 나타남
- `just private-risk-audit`의 HIGH 항목을 이해/수용하지 못함
- backup dry-run destination이 `/`, `$HOME`, repo root, marker 없는 drive로 나옴
- restore가 staging이 아니라 live home으로 직접 쓰려고 함
- macOS `full` dry-run에서 예상 밖의 app-state/database copy가 보임
- Ubuntu dry-run이 Ubuntu 외 distro logic으로 흐름

## Emergency external-drive backup

Repo는 외장 드라이브에도 clone/pull해서 sync합니다. 대용량 사용자 데이터는 repo 안이 아니라 외장 드라이브 root sibling directory에 둡니다.

```text
/Volumes/<EmergencyDrive>/
├── .workstation-backup-drive.json
├── workstation-bootstrap/        # this repo clone/pull
├── Desktop/
├── Documents/
├── Downloads/
├── Workspace/
├── Pictures/
├── Movies/
├── Music/
├── Public/
└── _backup-meta/
```

Dry-run:

```bash
just backup-plan DRIVE=/Volumes/<EmergencyDrive>
```

Apply:

```bash
just backup-apply DRIVE=/Volumes/<EmergencyDrive>
```

Restore는 live home이 아니라 staging이 기본입니다.

```bash
just restore-plan DRIVE=/Volumes/<EmergencyDrive>
scripts/restore-user-dirs.sh --drive /Volumes/<EmergencyDrive> --apply --destination ~/Restore-Staging/YYYYMMDD
```

자세한 내용: `docs/emergency-backup-layout.md`

## 주요 명령

```bash
just --list
just install
just doctor
just verify
just installer-smoke
just terminal-parity
just chezmoi-diff
just chezmoi-diff-full
just chezmoi-apply
just render-matrix
just agents
just agent-clis
just private
just private-status
just public-boundary
just op-status
just secrets-status
just drift
just private-risk-audit
just public-audit
just manifest-check
just backup-smoke
just ubuntu-smoke
```

## Repo surface: 무엇이 필요한가?

요약:

- **핵심 유지:** `install.sh`, `bootstrap.sh`, `Justfile`, `packages/`, `scripts/install-*`, `scripts/verify-*`, `.chezmoi*`, terminal dotfiles, backup/restore scripts.
- **고급/정책 문서로 유지:** security/public/private/readiness/backup docs.
- **레거시이지만 당장 삭제하지 않음:** `masterplan.md`, `scripts/sanitize-import.sh`, `import-init*` recipes. Init provenance와 re-import 안전장치라 quick start에서는 숨기되 보존합니다.
- **미래 cleanup 후보:** Nix phase note, 너무 작은 platform docs, import-init tooling은 bootstrap이 실제 머신에서 충분히 검증된 뒤 archive/remove 여부 결정.

자세한 검토: `docs/repo-surface-review.md`

## Repo layout

- `get.sh` — one-line entry for a new machine (clone, then `install.sh`)
- `install.sh` — interface-first first-run installer wrapper
- `bootstrap.sh` — deterministic bootstrap engine for automation/testing
- `packages/` — Homebrew, MAS, apt, VS Code, language-tool manifests
- `backup/` — user directory backup manifest/excludes
- `scripts/` — install/audit/backup/restore/verification scripts
- `.chezmoi*`, `dot_*`, `private_dot_*` — chezmoi source files
- `docs/` — platform, backup, security, verification, cleanup policy
- `masterplan.md` — historical Init v2 planning record, not the first-run guide
