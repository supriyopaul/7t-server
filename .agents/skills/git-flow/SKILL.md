---
name: git-flow
description: Use when managing, creating, merging, or pushing branches/commits, or updating secrets in GitHub for this repository.
---

# Git Workflow & Secret Management Guide

This skill defines the Git branching model, commit message conventions, secrets management, and push-time security checks for this repository.

---

## 1. Branching Strategy

*   **Primary Branch**: `main`.
*   **Direct Commits**: Safe, low-risk, and minor changes (bug fixes, docs, refactors, configuration additions) can be committed directly to `main` to maintain development velocity.
*   **Feature Branches**: For large, risky, or multi-step changes, use descriptive branch names:
    *   `feature/<name>` for new capabilities.
    *   `bugfix/<name>` for complex fixes.
    *   `hotfix/<name>` for urgent production fixes.
*   **Clean merges**: When working on feature branches, keep them up-to-date with `main` via rebase or merge, and merge into `main` once tested.

---

## 2. Commit Message Conventions

Commit messages must be concise, structured, and informative. Use the following prefix types:
*   `feat`: A new feature or capability.
*   `fix`: A bug fix.
*   `docs`: Documentation changes only.
*   `security`: Security improvements, credentials cleanup, or hardening.
*   `refactor`: Code changes that neither fix bugs nor add features.
*   `chore`: Tooling, build system, dependency updates, or internal task files.

### Example format:
```text
prefix: short description of what changes

- Bullet point explaining key change 1
- Bullet point explaining key change 2
```

---

## 3. Secrets & Environment Configuration

*   **Zero Credentials in Git**: Never track `.env` or `config.env` files in git. They are listed in `.gitignore`.
*   **GitHub Secret Storage**: The repository configuration template is stored as a single GitHub repository secret named `MEDIA_SERVER_ENV`.
*   **Updating GitHub Secret**:
    If `.env` parameters or new variables are added, update the GitHub repository secret using the GitHub CLI (`gh`):
    ```bash
    GITHUB_TOKEN="" gh secret set MEDIA_SERVER_ENV --repo supriyopaul/7t-server < media-server/.env
    ```
*   **Listing Secrets**:
    To verify repository secrets:
    ```bash
    GITHUB_TOKEN="" gh secret list --repo supriyopaul/7t-server
    ```

---

## 4. Pre-Push Security Scan

Before executing `git push`, perform a programmatic sweep of the staged files to ensure no sensitive data (passwords, tokens, raw IP addresses) is accidentally committed.

1.  **Check Untracked/Staged Env files**:
    Ensure `.env` or `config.env` files are not listed in `git status`:
    ```bash
    git status
    ```
2.  **Scan for hardcoded default credentials**:
    Run a search on the git index files for common defaults (e.g. `12345##` or credentials variables):
    ```bash
    git ls-files | xargs grep -rn "12345##" 2>/dev/null || echo "[✓] Clean"
    ```
3.  **Confirm ignore rules**:
    Verify that `.env` files are correctly ignored:
    ```bash
    git check-ignore media-server/.env config.env
    ```
