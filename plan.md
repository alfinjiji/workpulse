# WorkPulse

**WorkPulse** is a unified, cross-platform work management application built with **Flutter**, designed first for **Linux Desktop** with a modular architecture ready for **Android and iOS**.

It bridges high-level project planning and hands-on daily execution—bringing GitHub Projects Kanban boards, task management, personal todos, and smart reminders together with local Linux developer environment controls (single-instance Docker project switching, interactive container shells, and `Makefile` automation).

---

## Core Capabilities

### 1. Work & Project Management *(Cross-Platform Core)*
- **GitHub Repository & Project Sync:** Connect your GitHub account and select specific repositories to track in your workspace.
- **Kanban Board Integration:** View and manage GitHub Projects v2 Kanban boards directly inside WorkPulse—create tasks, edit details, and move cards across status columns in real time.
- **Personal Todo Lists:** Maintain lightweight, per-project checklists for daily action items and quick notes alongside formal GitHub issues.
- **Smart Reminders & Notifications:** Schedule time-based reminders with native Linux desktop notifications (and mobile push/local alerts in future releases).

### 2. Local Workspace & Environment Control *(Linux Desktop)*
- **Global Docker Status Monitor:** View real-time Docker daemon health, running containers, resource usage, and exposed ports across your machine.
- **Single-Active-Project Switcher:** Enforce a clean, resource-efficient workflow—starting a project automatically stops any currently running project stack before spinning up the newly selected environment.
- **Interactive Container Shell:** Attach directly to running Docker containers (`bash` / `sh`) via an embedded terminal inside the app without switching windows.
- **Visual `Makefile` Runner:** Automatically detect project `Makefile` targets and run common workflows (`make up`, `make migrate`, `make test`, etc.) with live log streaming from the UI.

---

## Architecture & Tech Stack

WorkPulse is built with a **platform-aware modular architecture** so core work-management features share 100% of their business logic across desktop and mobile, while OS-specific integrations cleanly isolate Linux system capabilities:

- **UI Framework:** Flutter (Dart) — responsive layout adapting from desktop navigation rails to mobile bottom navigation.
- **Local Persistence:** SQLite (`drift`) for offline-first project mappings, quick todos, and reminder schedules.
- **Secure Credential Storage:** `flutter_secure_storage` backed by Linux Secret Service (`libsecret`) on desktop and Keystore/Keychain on mobile.
- **API Integration:** GitHub REST & GraphQL API v4 (for repositories, issues, and GitHub Projects v2).
- **Linux System Layer (`Platform.isLinux`):** Native process orchestration (`dart:io`) for Docker Compose / `Makefile` execution and PTY terminal emulation (`xterm` + `flutter_pty`) for container shell access.

---

## Project Structure

```text
workpulse/
├── lib/
│   ├── core/                  # Theme, responsive layout, secure storage, local DB
│   ├── features/
│   │   ├── github_sync/       # GitHub OAuth/PAT auth & repository selector
│   │   ├── kanban/            # GitHub Projects v2 board, task CRUD, status sync
│   │   ├── todos_reminders/   # Local checklists & scheduled OS notifications
│   │   └── environment/       # Linux-only Docker switcher, PTY shell & Makefile UI
│   └── platform/              # Platform capability interfaces (Linux vs. Mobile)
├── linux/                     # Linux desktop runner & GTK configuration
└── test/                      # Unit and widget tests
