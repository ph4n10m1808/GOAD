# wazuh_agent

- Extension name : `wazuh_agent`
- Description : Install the Wazuh agent on the Windows domain machines and connect it to an existing manager
- Compatibility  : *
- Providers : no machine is added
- Settings : environment variables, see `extensions/wazuh_agent/README.md`

This fork replaces the upstream `wazuh` extension, which added a `wazuh` machine with its own manager.

```
install_extension wazuh_agent
```
