import Foundation

// mblab: the MacBridge lab tool. One command per Phase 0 spike; each is
// read-only unless its help says otherwise. Results: Lab/Results/.

setvbuf(stdout, nil, _IOLBF, 0)
let all = Array(CommandLine.arguments.dropFirst())
let rest = Array(all.dropFirst())

switch all.first {
case "tls": await TLSCommand.run(rest)
case "net": NetworkCommand.run(rest)
case "session": SessionCommand.run(rest)
case "metrics": MetricsCommand.run(rest)
case "media": MediaCommand.run(rest)
default:
    print("""
    mblab: MacBridge lab tools (Phase 0 spikes)

      mblab tls selftest                 S1  mutual TLS cases on loopback
      mblab tls qrtest                   S1  terminal QR code round trip
      mblab tls server [--port N] [--allow PIN]... [--host ADDR]... [--qr large|compact|none] [--open-qr]
                                         S1  test server for the LabPairing iPhone app
      mblab tls client --host H [--port N] --pin PIN
      mblab net [watch] [--show]         S3  network fingerprint (watch: follow changes)
      mblab session                      S4  log active-user, lock and sleep signals
      mblab metrics [report|watch|loadtest|cost N]
                                         S6  metric readers against top, vm_stat, netstat, df, pmset
      mblab media                        S7  audio output, volume/mute, Accessibility, media apps

    The S2 key-storage check is the LabKeyStorage Mac app (Lab/Apps).
    Results of every spike: Lab/Results/.
    """)
}
