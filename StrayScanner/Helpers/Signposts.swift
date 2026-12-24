//
//  Signposts.swift
//  StrayScanner
//

import os

/// Marks the steps that should be fast. To see how long they take, record the app with Instruments and its os_signpost instrument.
let signposter = OSSignposter(subsystem: "StrayScanner", category: "Performance")
