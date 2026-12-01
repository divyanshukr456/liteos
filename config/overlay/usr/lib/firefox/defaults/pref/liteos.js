// LiteOS low-RAM defaults
pref("dom.ipc.processCount", 2);                 // fewer content processes
pref("browser.tabs.unloadOnLowMemory", true);    // unload idle tabs before RAM runs out
pref("browser.cache.disk.enable", false);        // HDD cache is slower than RAM cache
pref("browser.cache.memory.capacity", 65536);    // 64 MB memory cache
pref("browser.sessionstore.interval", 60000);    // write session file less often
pref("browser.newtabpage.activity-stream.feeds.topsites", false);
pref("extensions.pocket.enabled", false);
