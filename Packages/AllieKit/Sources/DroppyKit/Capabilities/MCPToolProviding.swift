//
//  MCPToolProviding.swift
//  DroppyKit
//
//  Actions a droplet offers to AI apps through Droppy's MCP server (1.21.0).
//
//  Droppy runs a Model Context Protocol server that AI apps such as Claude,
//  Cursor and Codex connect to. A droplet that adopts this protocol lists a
//  few typed tools there: a name, a sentence the model reads, a JSON Schema
//  for the arguments, and a function that runs one call. The host does the
//  rest: permission, the question before a destructive tool, timeouts and
//  the activity log.
//

import Foundation

/// One action a droplet offers to AI apps through Droppy's MCP server.
///
/// ```swift
/// DropletMCPTool(
///     name: "add_city",
///     title: "Add a city",
///     summary: "Adds a city to World Clock. Takes {\"city\": \"Lisbon\"}.",
///     inputSchemaJSON: #"{"type":"object","properties":{"city":{"type":"string"}},"required":["city"]}"#
/// )
/// ```
public struct DropletMCPTool: Sendable, Equatable {
    /// The tool's name within your droplet: a lowercase letter, then up to 31
    /// lowercase letters, digits and underscores (`add_city`). Unique within
    /// the droplet. Droppy lists it to AI apps as
    /// `droplet_<your id>_<name>`, shortened with a hash when that is longer
    /// than 48 characters.
    public let name: String

    /// A short title in sentence case, shown in Droppy's activity log and in
    /// the question Droppy asks before a destructive tool.
    public let title: String

    /// What the tool does and what it returns, in a sentence or two. This is
    /// what the model reads to decide when to call it, so be specific.
    public let summary: String

    /// A JSON Schema object describing the arguments, as JSON text.
    /// `{"type":"object"}` (the default) takes no arguments.
    public let inputSchemaJSON: String

    /// True when the tool deletes or overwrites something the user cannot get
    /// back. Droppy then asks the user before every call, and lists the tool
    /// only while "Delete and clear items" is allowed too.
    public let isDestructive: Bool

    /// Creates a tool description.
    public init(
        name: String,
        title: String,
        summary: String,
        inputSchemaJSON: String = "{\"type\":\"object\"}",
        isDestructive: Bool = false
    ) {
        self.name = name
        self.title = title
        self.summary = summary
        self.inputSchemaJSON = inputSchemaJSON
        self.isDestructive = isDestructive
    }
}

/// Adopt to offer typed tools to AI apps through Droppy's MCP server
/// (DroppyKit 1.21.0).
///
/// Return your tools from ``mcpTools`` and run one call in
/// ``performMCPTool(named:argumentsJSON:)``. Arguments arrive as a JSON object
/// in text, exactly as the AI app sent them: treat them as untrusted input,
/// check every field, and never run anything an argument names. Return plain
/// text or JSON text; Droppy hands JSON to the app as structured content.
/// Throw an error with a readable `localizedDescription` to fail a call.
///
/// ```swift
/// var mcpTools: [DropletMCPTool] {
///     [DropletMCPTool(name: "list_cities", title: "List cities",
///                     summary: "Returns the cities World Clock shows, as a JSON array of names.")]
/// }
///
/// func performMCPTool(named name: String, argumentsJSON: String) async throws -> String {
///     switch name {
///     case "list_cities": return try String(decoding: JSONEncoder().encode(model.cities), as: UTF8.self)
///     default: throw ToolError.unknown(name)
///     }
/// }
/// ```
///
/// Droppy reads ``mcpTools`` when your droplet starts and whenever droplets
/// change, so keep it cheap and stable. A tool with an invalid name, an empty
/// title or summary, or a schema that is not a JSON object is left out, and
/// at most 32 tools are listed. A call that runs longer than 60 seconds is
/// answered with a timeout and your task is cancelled.
///
/// Actions you register through ``DropletShortcutsService`` are offered to AI
/// apps too, without arguments, so a droplet that only needs "do the thing
/// its shortcut does" needs nothing from this protocol. See <doc:MCPTools>.
///
/// - Note: Maturity: Supported. Host support: listed since DroppyKit 1.21.0.
///   Droppy lists your tools only after the user switches on its MCP droplet
///   (Settings, Droplet Store, MCP) and allows "Browse and manage droplets"
///   on that page, and asks the user before every call to a tool marked
///   ``DropletMCPTool/isDestructive``. A host older than 1.21.0 never asks
///   for them, so declare `minAPI` 1.21.0.
@MainActor public protocol MCPToolProviding: Droplet {
    /// The tools this droplet offers right now.
    var mcpTools: [DropletMCPTool] { get }

    /// Runs one tool. `argumentsJSON` is a JSON object as text; return plain
    /// text or JSON text for the AI app.
    func performMCPTool(named name: String, argumentsJSON: String) async throws -> String
}
