import Foundation

enum SpeechHints {
    // Keep common terms first so they survive the shorter Whisper prompt budget.
    static let rtlEDA = [
        "RTL", "EDA", "Verilog", "SystemVerilog", "VHDL", "Chisel", "FPGA", "ASIC", "SoC", "NoC",
        "FIFO", "AXI", "AXI4-Lite", "APB", "FSM", "ready/valid", "backpressure",
        "CDC", "RDC", "UVM", "SVA", "testbench", "lint", "assertion",
        "STA", "SDC", "WNS", "TNS", "setup time", "hold time", "slack",
        "synthesis", "netlist", "floorplan", "CTS", "routing", "DRC", "LVS",
        "跨时钟域", "亚稳态", "时序收敛", "逻辑综合", "布局布线",
        "always_ff", "always_comb", "SpinalHDL", "SRAM", "BRAM", "时钟门控",
        "formal equivalence", "波形", "clock skew", "false path", "multicycle path",
        "placement", "signoff", "PVT", "PPA", "DFT", "scan chain", "GDSII", "LEF", "DEF", "UPF", "SPEF",
        "Design Compiler", "PrimeTime", "VCS", "Verdi", "Innovus", "Genus",
        "Vivado", "Quartus", "Yosys", "OpenROAD", "Verilator"
    ]

    static func phrases(custom: String, includeRTLEDA: Bool) -> [String] {
        let separators = CharacterSet(charactersIn: ",，、;；").union(.newlines)
        let terms = custom.components(separatedBy: separators) + (includeRTLEDA ? rtlEDA : [])
        var seen = Set<String>()
        return terms.compactMap { raw in
            let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty, seen.insert(term.lowercased()).inserted else { return nil }
            return term
        }
    }

    static func whisperPrompt(phrases: [String], language: VoiceSettings.Language,
                              automaticPunctuation: Bool) -> String {
        // Whisper treats a prompt as preceding transcript. End with a short
        // example of punctuated speech instead of a comma-separated word list.
        let example = !automaticPunctuation ? "" : language == .chinese
            ? "这是一段听写。请问，现在可以继续吗？可以，我们接着说。"
            : "This is a short dictation. Are you ready? Yes, let's continue."
        let separator = language == .chinese ? "。" : ". "
        var selected: [String] = []
        var remaining = 512 - (example.isEmpty ? 0 : example.count + separator.count)
        for phrase in phrases {
            let length = phrase.count + (selected.isEmpty ? 0 : 2)
            guard length <= remaining else { continue }
            selected.append(phrase)
            remaining -= length
        }
        let terms = selected.joined(separator: ", ")
        if example.isEmpty { return terms }
        return terms.isEmpty ? example : terms + separator + example
    }
}
