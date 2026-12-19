# frozen_string_literal: true

require "json"

module DraftTools
  # A league's scoring rules: points per stat, keyed by ESPN's stat abbreviations
  # (+SportsIngest::ESPN::Read::StatIds+), plus per-slot overrides and roster slots.
  #
  # Rules come from ESPN league settings ({.from_settings}) or from a JSON file shaped like the
  # ScoringSystem tab of the draft spreadsheet ({.from_scoring_system}: one label and one points
  # value per row). Both give the same object, so {#diff} can check one against the other
  # (ADR 0002 in +docs/adr/0002-scoring-rules-json-and-gem-dependency.md+).
  #
  # @example Load from ESPN and save as JSON
  #   settings = SportsIngest::ESPN::Read::LeagueSettings.new(game: :football).fetch(12_345, season: 2026)
  #   rules = DraftTools::ScoringRules.from_settings(settings)
  #   rules.points("PY") # => 0.04
  #   File.write("rules.json", rules.to_json)
  #
  # @example Load from a ScoringSystem-shaped JSON file and check it against ESPN
  #   tab = DraftTools::ScoringRules.from_scoring_system(JSON.parse(File.read("tab.json")), game: :football, season: 2026)
  #   tab.diff(rules) # => {} when they match
  class ScoringRules
    # Raised for JSON or tab rows that can't be turned into rules.
    class Error < StandardError; end

    # ScoringSystem tab labels (the spreadsheet's stat column names) => ESPN football abbreviations.
    # Only labels seen in full in the sheet's column headers are listed (the sheet shows several
    # truncated); a label scored at 0 may be missing here, a nonzero one that is missing raises.
    FOOTBALL_TAB_LABELS = {
      "CMP" => "PC", "ATT" => "PA", "CMP%" => "CMP%",
      "PassingYDS" => "PY", "PassingTD" => "PTD", "PassingINT" => "INT",
      "RushingYDS" => "RY", "RushingY/A" => "YPC", "RushingTD" => "RTD",
      "ReceivingREC" => "REC", "ReceivingYDS" => "REY", "ReceivingTD" => "RETD",
      "FumbleForced" => "FF", "Sacks" => "SK", "Safety" => "SF",
      "FGM" => "FG", "FGA" => "FGA", "XPM" => "PAT", "XPA" => "PATA"
    }.freeze

    # @return [Symbol] +:football+ or +:hockey+
    attr_reader :game
    # @return [Integer, nil] ESPN's season ID
    attr_reader :season
    # @return [Hash{String => Float}] stat abbreviation => points
    attr_reader :scoring
    # @return [Hash{String => Hash{String => Float}}] slot name => {stat abbreviation => points}
    attr_reader :scoring_by_slot
    # @return [Hash{String => Integer}] slot name => count
    attr_reader :roster_slots

    # @param game [Symbol, String] +:football+ or +:hockey+
    # @param scoring [Hash{String => Numeric}] stat abbreviation => points
    # @param season [Integer, nil]
    # @param scoring_by_slot [Hash] slot name => {abbreviation => points}
    # @param roster_slots [Hash{String => Integer}]
    # @raise [ArgumentError] for an unknown game
    def initialize(game:, scoring:, season: nil, scoring_by_slot: {}, roster_slots: {})
      @game = segment_to_game(game)
      @season = season
      @scoring = scoring.to_h { |abbrev, points| [abbrev.to_s, Float(points)] }.freeze
      @scoring_by_slot = scoring_by_slot.to_h do |slot, stats|
        [slot.to_s, stats.to_h { |abbrev, points| [abbrev.to_s, Float(points)] }.freeze]
      end.freeze
      @roster_slots = roster_slots.to_h { |slot, count| [slot.to_s, Integer(count)] }.freeze
    end

    # Builds rules from the Hash +SportsIngest::ESPN::Read::LeagueSettings#fetch+ returns.
    # Stat IDs ESPN scores but the library has no name for raise, so a rule is never dropped.
    #
    # @param settings [Hash] league settings (+:game+, +:season+, +:scoring+, +:scoring_by_slot+, +:roster_slots+)
    # @return [ScoringRules]
    # @raise [Error] if a scored stat ID has no abbreviation
    def self.from_settings(settings)
      game = settings.fetch(:game)
      name = ->(id) { abbrev_for(game, id) }
      new(
        game: game, season: settings[:season],
        scoring: settings.fetch(:scoring).to_h { |id, points| [name.call(id), points] },
        scoring_by_slot: settings.fetch(:scoring_by_slot, {}).transform_values do |stats|
          stats.to_h { |id, points| [name.call(id), points] }
        end,
        roster_slots: settings.fetch(:roster_slots, {})
      )
    end

    # Builds rules from rows shaped like the ScoringSystem tab: label => points.
    # Labels are the tab's names ({FOOTBALL_TAB_LABELS}) or ESPN abbreviations. A label with no
    # known stat is skipped when it scores 0, since the tab lists every column.
    #
    # @param rows [Hash{String => Numeric}] label => points
    # @param game [Symbol, String] +:football+ (the tab labels are football's)
    # @param season [Integer, nil]
    # @return [ScoringRules]
    # @raise [Error] for a nonzero label with no known stat, or a non-numeric value
    def self.from_scoring_system(rows, game:, season: nil)
      known = SportsIngest::ESPN::Read::StatIds.for(game).values.to_h { |stat| [stat[:abbrev], true] }
      labels = (game.to_s == "football") ? FOOTBALL_TAB_LABELS : {}
      scoring = rows.each_with_object({}) do |(label, points), out|
        raise Error, "#{label.inspect} has no numeric points: #{points.inspect}" unless points.is_a?(Numeric)

        abbrev = labels[label] || (label if known[label])
        if abbrev then out[abbrev] = points
        elsif !points.zero? then raise Error, "no ESPN stat for the tab label #{label.inspect} (points #{points})"
        end
      end
      new(game: game, season: season, scoring: scoring)
    end

    # Builds rules from {#to_json} output.
    #
    # @param json [String]
    # @return [ScoringRules]
    # @raise [Error] if it isn't a JSON object with +game+ and +scoring+
    def self.from_json(json)
      data = JSON.parse(json)
      raise Error, "rules JSON needs an object with game and scoring" unless data.is_a?(Hash) && data["game"] && data["scoring"].is_a?(Hash)

      new(game: data["game"], season: data["season"], scoring: data["scoring"],
        scoring_by_slot: data["scoring_by_slot"] || {}, roster_slots: data["roster_slots"] || {})
    rescue JSON::ParserError, ArgumentError, TypeError => e
      raise Error, "bad rules JSON: #{e.message}"
    end

    # @param abbrev [String] a stat abbreviation such as +"PY"+
    # @param slot [String, nil] a lineup slot whose override applies, such as +"D/ST"+
    # @return [Float] points per unit; 0.0 for a stat the league doesn't score
    def points(abbrev, slot: nil)
      scoring_by_slot.dig(slot, abbrev) || scoring.fetch(abbrev, 0.0)
    end

    # Where these rules and +other+ disagree. Stats scored at 0 count as absent. Slot overrides
    # appear under +"<slot>:<abbrev>"+. Compares scoring only, not roster slots.
    #
    # @param other [ScoringRules]
    # @return [Hash{String => Array<Float>}] key => [mine, other's]; empty when they match
    def diff(other)
      mine = flat_points
      theirs = other.flat_points
      (mine.keys | theirs.keys).sort.to_h { |key| [key, [mine.fetch(key, 0.0), theirs.fetch(key, 0.0)]] }
        .reject { |_, (a, b)| (a - b).abs < 1e-9 }
    end

    # @return [Hash{String => Object}] +game+, +season+, +scoring+, +scoring_by_slot+, +roster_slots+
    def to_h
      {"game" => game.to_s, "season" => season, "scoring" => scoring,
       "scoring_by_slot" => scoring_by_slot, "roster_slots" => roster_slots}
    end

    # @return [String] pretty JSON that {.from_json} reads back
    def to_json(*)
      JSON.pretty_generate(to_h)
    end

    protected

    # Scoring and slot overrides as one Hash of nonzero entries.
    def flat_points
      flat = scoring.reject { |_, points| points.zero? }
      scoring_by_slot.each { |slot, stats| stats.each { |abbrev, points| flat["#{slot}:#{abbrev}"] = points } }
      flat
    end

    private

    def segment_to_game(game)
      SportsIngest::ESPN::Read::StatIds.segment(game) == "ffl" ? :football : :hockey
    end

    def self.abbrev_for(game, id)
      SportsIngest::ESPN::Read::StatIds.abbrev(game, id) ||
        raise(Error, "stat ID #{id} is scored but has no abbreviation in sports_ingest")
    end
    private_class_method :abbrev_for
  end
end
