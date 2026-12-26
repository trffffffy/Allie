---
title: "Building Allie: Turning the macOS Notch into a Dynamic Island"
published: false
tags: macos, swift, swiftui, opensource
---

The Mac has plenty of useful information scattered across windows, menu bar items, and shortcuts. Allie explores a different home for everyday actions: the notch, or a floating island on Macs without one.

## Combining SwiftUI and AppKit

SwiftUI makes it practical to compose the island, its widgets, and the settings screens from reusable views. AppKit handles the parts that need a macOS window and precise control over presentation. The island model coordinates what should be visible; the panel controller handles where it appears.

## Designing for a quiet idle state

The compact surface needs to be readable at a glance. Expanded views have more room for controls, but they still share the same visual tokens. On newer macOS versions the app can use Liquid Glass; accessibility settings influence how effects and motion are presented.

## Building the launcher and extensions

Vela brings keyboard search into the same app. Its integration connects search surfaces with features such as clipboard history and notes. Allie also has an extension store and local importer. Extension availability and the terms of each extension are separate from the app’s own code.

## Shipping for two architectures

The release build produces arm64 and x86_64 slices and combines them into a universal app. Keeping the SDK dependency reproducible is an important part of making that process repeatable for contributors.

## What the first release taught me

A release needs more than a working interface. Contributors need a clear build path, and users need accurate information about external services and third-party components. Those are the next pieces I’m working to make easier to understand.

Explore [Allie on GitHub](https://github.com/trffffffy/Allie) or visit [the website](https://useallie.pages.dev/).
