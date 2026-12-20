**Pre-release** - 2026-12-20

## New

- add login requirement toggle to gateway route form
- add ingress auth endpoints with cross-host session handoff
- route protected ingress hosts through a forward auth middleware
- add auth_required flag to ingress routes

## Fixed

- always set the secure flag on the ingress session cookie
