# Device Tunnel and Verification

Use this reference to install and test the user's target app. Run HDC on the selected SSH build host; the phone runs AgentGo and the target app.

## Reverse SSH forwarding

The connection path is:

```text
HDC on the build host
  -> build-host loopback port
  -> AgentGo reverse SSH forwarding
  -> phone's current wireless-debugging IP and port
```

Have the user enable wireless debugging in the phone's developer settings if needed. In AgentGo's Ports pane for the selected SSH machine, reuse or create a **remote** forwarding rule. Use the phone's currently displayed wireless-debugging address; the port can change when wireless debugging restarts.

| Field | Value |
| --- | --- |
| Direction | Remote: the SSH machine accesses a service on the phone |
| Remote listen address | `127.0.0.1` |
| Remote listen port | A free port, such as `13379` |
| Phone target host and port | The current wireless-debugging address from the phone |
| Allow external access | Off |

Do not substitute a local forwarding rule, expose HDC on `0.0.0.0`, or open a public firewall port. The phone-side target is the address shown by the developer settings; do not assume it is `127.0.0.1`.

Start the rule, keep the controller AgentGo in the foreground during long transfers, and have the user keep the phone unlocked. First-time authorization of the build host may require confirmation on the phone. Device enrollment in a signing profile and HDC connection authorization are separate requirements.

## HDC commands

Locate `hdc` in the chosen SDK. On the **build host**, set `HDC_TARGET` to the loopback endpoint of the running mapping. The following uses `13379` only as an example:

```sh
HDC_TARGET=127.0.0.1:13379
hdc tconn "$HDC_TARGET"
hdc list targets -v
```

Check that this exact target is `Connected`; a running mapping alone does not prove HDC authorization. Always pass `-t "$HDC_TARGET"` for installation, shell, and log commands so another connected device cannot be selected implicitly.

Before installation, inspect the HAP's embedded `module.json` locally on the build host. For example, `unzip -p "$HAP_PATH" module.json` can expose the actual app identity. Compare it with the selected product, and verify the package came from the successful signing step. A debug flag or metadata inspection is not cryptographic signature verification; the platform still validates the install.

After binding `HAP_PATH`, `TARGET_BUNDLE`, and `TARGET_ABILITY` to the inspected target:

```sh
hdc -t "$HDC_TARGET" install -r "$HAP_PATH"
hdc -t "$HDC_TARGET" shell bm dump -n "$TARGET_BUNDLE"
# Coordinate foreground interaction with the user before launching.
hdc -t "$HDC_TARGET" shell aa start -b "$TARGET_BUNDLE" -a "$TARGET_ABILITY"
hdc -t "$HDC_TARGET" shell pidof "$TARGET_BUNDLE"
```

Wait for an explicit successful installation result; neither transfer progress nor a zero process exit by itself is sufficient. Then confirm the expected bundle/version/update state. Once a current PID is known, bounded log capture can use `hdc -t "$HDC_TARGET" shell hilog -x -P "$TARGET_PID"`. Check the installed HDC's help when options differ. Avoid printing credentials or unrelated application logs.

Opening the target app can background the controller and eventually break the tunnel. Complete long transfers first; coordinate launch and inspection as a short device-verification step, and return to AgentGo when needed. Never promise that the tunnel survives background suspension or process termination.

For UI changes, inspect the actual device using an available authorized device tool, HDC screenshot/layout capture, or user feedback. Verify keyboard, navigation, and affected controls; follow any project-specific foldable checks. Do not mark unseen UI as verified.

## Recover from an interruption

- **HDC target missing or offline:** check the selected mapping's state, current phone debug address, controller lifecycle, and host authorization. Restart only the affected mapping and reconnect the same target after correcting the cause.
- **Port busy:** identify its owner. Reuse a matching tunnel or choose a different free loopback port; do not terminate unrelated services or HDC servers.
- **Install stalled after lock/backgrounding:** restore the controller and connection, then inspect whether the target package was installed before retrying once. Do not claim the HAP transfer resumes from its previous offset. If the retry still stalls, stop repeated installs and report the connection evidence and needed user action.
- **Signature or profile mismatch:** compare the target identity, certificate, profile, device enrollment, and installed package. Fix the build/signing inputs. Do not uninstall or erase user data as an automatic fallback.
- **Build passes but launch fails:** collect the target app's logs and inspect the ability name and packaged assets. Keep the result classified as installed but not successfully verified.

Launching a signed app, interacting with it, and verifying the requested behavior are separate checks. Record precisely which ones completed.
