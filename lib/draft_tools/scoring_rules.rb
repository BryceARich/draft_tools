# frozen_string_literal: true

require "json"

module DraftTools
  # A league's scoring rules: points per stat, keyed by ESPN's stat abbreviations
  # (+SportsIngest::ESPN::Read::StatIds+), plus per-slot overrides and roster slots.
  #
  # Rules come from ESPN league settings ({.from_settings}) or from a JSON file ({.from_json})
  # whose +scoring+ maps stat abbreviations to points. Both give the same object, so {#diff} can
  # compare them (ADR 0002 in +docs/adr/0002-scoring-rules-json-and-gem-dependency.md+).
  #
  # @example Load from ESPN and save as JSON
  #   settings = SportsIngest::ESPN::Read::LeagueSettings.new(game: :football).fetch(12_345, season: 2026)
  #   rules = DraftTools::ScoringRules.from_settings(settings)
  #   rules.points("PY") # => 0.04
  #   File.write("rules.json", rules.to_json)
  #
  # @example Load from a saved file and compare with ESPN
  #   saved = DraftTools::ScoringRules.from_json(File.read("rules.json"))
  #   saved.diff(rules) # => {} when they match
  class ScoringRules
    # Raised for JSON or stat IDs that can't be turned into rules.
    class Error < StandardError; end

    # Raised for a league that isn't scored by points (head-to-head categories, roto), which the board
    # doesn't value yet (ADR 0008 in +docs/adr/0008-hockey-categories-vs-points.md+).
    class UnsupportedFormat < Error; end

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
    # @raise [UnsupportedFormat] if the league's +:scoring_type+ isn't a points format (+"H2H_POINTS"+,
    #   +"TOTAL_POINTS"+); settings with no +:scoring_type+ are taken as points
    def self.from_settings(settings)
      type = settings[:scoring_type].to_s
      unless type.empty? || type.end_with?("POINTS")
        raise UnsupportedFormat, "scoring type #{type} isn't supported; only points leagues are"
      end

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
