# Security Policy

## Reporting a vulnerability

Please don't report security vulnerabilities in public issues, discussions or pull requests.

Report them privately through GitHub: open the repository's [Security tab](https://github.com/open-southeners/ContainerApp/security) and choose **Report a vulnerability**. Only the maintainers can see the report. We'll reply there, work on a fix with you, and publish an advisory once a fixed release is out.

Include what you can: the affected version (from **About Container**), how to reproduce it, and what an attacker could do with it.

Vulnerabilities in Apple's `container` runtime or CLI themselves, which the app only talks to, belong to [apple/container](https://github.com/apple/container/security).

## Supported versions

Fixes go into the latest release. Older versions don't receive backported fixes; update to the latest release (`brew upgrade --cask container-app`).
