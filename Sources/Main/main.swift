import DevtopUI

// The whole app lives in the DevtopUI library; this program only starts it.
MainActor.assumeIsolated { DevtopLauncher.run() }
