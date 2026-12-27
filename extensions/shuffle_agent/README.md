# Shuffle host agent for GOAD

This opt-in extension installs the Shuffle host agent (Orborus in sensor mode) on the Windows domain machines (`dc01`, `dc02`, `srv02` in GOAD-Light). The machines then appear in Shuffle Security under Assets and Monitors.

The agent runs as `SYSTEM`. With response mode `full`, anyone with administrator access to Shuffle can run any command on every target, domain controllers included. Use it only in an isolated lab.

## Requirements

- Each guest resolves the Shuffle host name, trusts its certificate and reaches it on TCP 443.
- A monitoring group in Shuffle (Monitors page). Shuffle counts it as an environment, and the free edition allows one.
- The controller can download the agent from GitHub. Guests need no Internet access: the binary is checked against a pinned SHA-256 and copied over WinRM.

## Install

Give the connection values through the environment, so the group key is not stored in the instance workspace:

```bash
export SHUFFLE_AGENT_BASE_URL=https://shuffle.example.com   # add the path if Shuffle is served under one
export SHUFFLE_AGENT_QUEUE=goad                             # monitoring group name
export SHUFFLE_AGENT_ORG_ID=...                             # organization ID
read -rs SHUFFLE_AGENT_AUTH; export SHUFFLE_AGENT_AUTH      # group key
export SHUFFLE_AGENT_RESPONSE_ACTIONS=full                  # full, controlled (default) or false
./goad.sh -t install_extension -i INSTANCE_ID -e shuffle_agent
```

The install succeeds only after Shuffle has accepted the agent on every machine. Run it again to change a value or repair an agent.

| Response mode | Effect |
| --- | --- |
| `full` | Any command, remote control and isolation |
| `controlled` | Predefined scripts only, such as isolation |
| `false` | Inventory only |

## Files on the target

`C:\ProgramData\orborus` is readable by `SYSTEM` and Administrators only. `run-agent.ps1` holds the group key and passes it through environment variables, so it does not appear in process arguments or Sysmon events. `agent.log` is the agent log. The scheduled task `orborus-agent` starts the agent at boot.

## Uninstall

Run `uninstall_extension shuffle_agent` in the GOAD console. It removes the task, the process and the directory. Delete the machines or the group in Shuffle separately.
