// The modules nearly every file of the app uses, imported here for all of
// them. The app builds with MemberImportVisibility (Package.swift): a file
// sees a module's members only if it, or this file, imports the module.
// (Two of Opal's own are passed on elsewhere: MailCore in MailCoreEdges.swift,
// OpalDesign in Design.swift.)
//
// Keep it to Apple's own modules and Opal's. Never GRDB or Sparkle: what is
// listed here reaches every file, and GRDB's joined(separator:) once took
// over the one BoostScript meant, so Boosts' scripts came out wrong (0.7.0
// to 0.8.2). SharedImportsTests holds the list.
@_exported import Combine
@_exported import CoreGraphics
@_exported import OpalCoreClient
@_exported import SwiftUI
@_exported import WebKit
@_exported import os
