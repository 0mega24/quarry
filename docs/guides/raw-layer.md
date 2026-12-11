# Raw objects

Write an object that the typed options do not cover as plain OpenTofu JSON, next to your guests.

Use it for one thing only: a provider object that quarry has no option for yet, such as an API
token of a user. When quarry has an option, use the option: quarry checks it and the guards know it.

## The options

| Option | What it takes |
|---|---|
| `quarry.resources.<type>.<name>` | The body of a resource, as the provider's JSON syntax has it. |
| `quarry.data.<type>.<name>` | The body of a data source. |
| `quarry.imports` | A list of `{ to; id; }`: an object that exists and goes into the state. |

```nix
{
  quarry.resources.proxmox_virtual_environment_user_token.ci = {
    user_id = "ci@pve";
    token_name = "deploy";
  };
  quarry.data.proxmox_virtual_environment_version.pve = { };
  quarry.imports = [
    {
      to = "proxmox_virtual_environment_user_token.ci";
      id = "ci@pve!deploy";
    }
  ];
}
```

The bodies are not checked by quarry. The provider checks them in `tofu plan`, and the API in the
apply. Use the provider's attribute names (`user_id`, not `userId`).

## What to know

- A raw resource with the same type and name as one that quarry makes is an error. Rename it, or use
  the typed option.
- A raw object does not get `prevent_destroy`. Add `lifecycle.prevent_destroy = true;` to its body
  when it must not go.
- A raw import follows the same rule as every import: the plan may not also change the object. The
  guard of `quarry plan` refuses it.
