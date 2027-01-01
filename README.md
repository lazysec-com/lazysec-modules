# lazysec-modules

What [lazysec](https://github.com/lazysec-com/lazysec) knows about logs: how to read a line, and what counts as an attack. Modules are data, never code.

| Module | Reads | Finds |
|---|---|---|
| `nginx` | Access logs in Nginx's normal ("combined") format, on the server and in containers; better with `host="$host"` at the end of it | Code execution, searches for passwords, source code, admin tools, routers and backups, scanning |
| `ssh` | SSH logins in the systemd journal | Password and user name guessing, logins from new addresses |

## A module

```
ssh/
  module.toml    where the log is, and a pattern for each kind of line
  rules.toml     what counts as an attack, and how many are too many
  samples.toml   lines with the expected result
```

**Detection** (`[detect]` in `module.toml`, optional): how lazysec finds out if a server needs this module. One running service of `services`, one existing file of `files`, or one of its logs is enough. `default = "on"` switches it on at the first start; otherwise it is only suggested.

**Sources** (`[[source]]`): `type = "file"` with `paths` below `/var/log`, `"journal"` with `units` and `programs`, or `"docker"` with `images`, without a version. Containers are only read if the owner allowed it on the server.

**Events** (`[[event]]` in `module.toml`): the first pattern that fits a line wins. Each needs a field called `ip`. `keep` lists the fields that may be stored: leave out everything that can hold a secret. With `types`, `url` decodes a web address and splits off the part after `?` (the fields `path` and `url`; the second has both parts and cannot be kept), and `clf` reads the time. `trusts = true` is for events in which a visitor proved who they are, such as an SSH login: their address is not blocked automatically for 7 days. `web = true` is for requests to websites with the fields `method`, `path` and `status`, and if possible `size` and `host`: lazysec then finds suspects, attackers that also got normal answers.

**Rules** (`[[rule]]`): `where` must match, `unless` must not. `action` is `block`, `watch` or `off`. Without a `limit`, one event is enough. Rules with the same `limit` are counted together, and a rule can have a list of limits. `first_time` matches only new combinations of those fields.

For rules about visitors, `attack` says how sure it is: `"clear"` (nobody else does this; the usual value for `action = "block"`), `"likely"` (real visitors can do it too), or `"none"` (only a reason to look closer, such as a missing page). Attacks also count for the network of a visitor, for suspects and for AbuseIPDB. `report` is the fixed text a public report to AbuseIPDB may say about it, such as `".env files"`; only for clear attacks. `unless_browser = true` leaves out visitors that also load images, scripts or styles.

**Limits** (`[[limit]]`): `count` events `within` a time, for example `"10m"`. With `distinct`, only different values of that field count; numbers and long codes in a `path` are the same page. `suspect` is a smaller number for suspects. `hours` is how long a first block lasts, 24 if left out.

## Rules for patterns

- From `^` to `$`. Visitors choose part of the text, such as a user name `a from 203.0.113.9 port 1`. A careless pattern would block someone else.
- No look-around and no back-references, and a repeated group may only hold fixed text. Patterns that get slow on hostile lines are refused.
- Use `block` only if a normal visitor would practically never do this. Otherwise start with `watch`.

Every rule needs a sample that matches and one that does not; every event needs one with `forged = true`, which tries to pass off a wrong IP. Use only example addresses (`192.0.2.x`, `198.51.100.x`, `203.0.113.x`, `2001:db8::`), never lines from a real server.

Test, with both repositories next to each other: `cd ../lazysec && bun run modules`

## Releases

All modules are released together as one signed package. `./release.sh` proposes the next version from the commits (`feat:` for something new, `fix:` for a repair), and after your yes it saves the version, pushes, waits for the checks, signs and publishes. Servers use it a day later, or at once with `--urgent`.

Apache 2.0.
