# Wazuh agent for GOAD

This opt-in extension installs the Wazuh agent on the Windows domain machines (`dc01`, `dc02`, `srv02` in GOAD-Light) and connects it to a manager that already runs. It replaces the upstream `wazuh` extension, which added an 8 GB `WAZUH` machine with its own manager.

The agent runs as `SYSTEM`. Whoever controls the manager can run its active-response commands on every target. Use it only in an isolated lab.

## Requirements

- Each guest resolves the manager name and reaches it on TCP 1514 and 1515.
- The agent group exists on the manager.
- The controller can download the agent from `packages.wazuh.com`. Guests need no Internet access: the package is checked against a pinned SHA-512 and copied over WinRM.

## Install

```bash
export WAZUH_AGENT_MANAGER=wazuh.example.com
export WAZUH_AGENT_GROUP=goad-windows               # default: default
export WAZUH_AGENT_CA_FILE=/path/to/ca.crt          # CA of the manager's enrollment certificate
export WAZUH_AGENT_PASSWORD_FILE=/path/to/authd.pass
export WAZUH_AGENT_RESPONSE_DIR=/path/to/response   # optional: soc-*.cmd and soc-*.ps1
export WAZUH_AGENT_RESTORE_DIR=/path/to/saved       # optional: <host>/client.keys and <host>/soc-tools.zip
./goad.sh -t install_extension -i INSTANCE_ID -e wazuh_agent
```

The install succeeds only after the manager has accepted the agent on every machine. A saved `client.keys` keeps the old agent ID after the lab is rebuilt; it is used only while the machine has no key. The manager address and group are written at installation: to change them, uninstall first.

## Uninstall

Run `uninstall_extension wazuh_agent` in the GOAD console. Delete the agents on the manager separately.
