# In: $host, $jobs (name -> hours), and systemctl's $failed, $timers (JSON) and $runs (key=value blocks).
($timers | map({ key: .unit, value: . }) | from_entries) as $timer
| [ $runs | split("\n\n")[] | [ split("\n")[] | capture("(?<key>[^=]+)=(?<value>.*)") ] | from_entries ] as $runs
| {
    $host,
    problems: (
      [ $failed[] | { unit, what: "failed" } ]
      + [ $jobs | to_entries[] | .value as $hours | $timer[.key + ".timer"] as $t
          | { unit: (.key + ".service"),
              what: (if $t == null then "has no timer"
                # A timer that has not fired yet is still waiting for its first run.
                elif ($t.last // 0) > 0 and now - $t.last / 1e6 > $hours * 3600 then "is overdue"
                else empty end) } ]
      # A job stopped midway, as a deploy can do, still counts as successful to systemd.
      + [ $runs[] | select(.ActiveState == "inactive" and .ExecMainStatus != "0")
          | { unit: .Id, what: "did not finish its last run" } ]
      | unique_by(.unit)
    )
  }
