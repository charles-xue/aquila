## Summary

Describe the user-visible problem, root cause, and resulting behavior.

## Linked Issue

Closes #<!-- issue number, or remove if not applicable -->

## Scope

- [ ] Go backend / WebSocket relay (`backend/`)
- [ ] Web client (`web/`)
- [ ] macOS client (`macos/`)
- [ ] iOS client (`ios/`)
- [ ] Android client (`android/`)
- [ ] Solutions / Documentation / Templates (`solutions/`, `docs/`, `README*.md`, `.github/`)

## Validation Performed

- [ ] `go -C backend vet ./... && go -C backend test -race -count=1 ./...`
- [ ] `python3 scripts/check-public-content.py`
- [ ] Web build / relevant client build & tests (`web/`, `macos/`, `ios/`, `android/`)
- [ ] Manual end-to-end flow / browser or OBS verification (when UI or streaming is affected)

## Public Safety Checklist

- [ ] I confirm this PR contains no API keys, deployment passwords, user recordings, private deployment configuration, or proprietary model assets.
