# frozen_string_literal: true

module Chemomer
  # Global READ-ONLY content: the values every Ractor may read.
  #
  # Ractor safety is a two-sided architecture:
  #
  # - **Global** (this module) — read-only content: load-time tables
  #   (`Global.freeze` on a constant) and the few values that must
  #   cross the Ractor boundary (`Global.publish`, main Ractor only,
  #   each publication carrying the reason it is safe to share).
  # - **Context** — everything else: per-Ractor caches, handles and
  #   configuration. Context is never published; a worker builds its
  #   own.
  #
  # The store is copy-on-write and shareable: a worker reads the
  # frozen snapshot the main Ractor published, never a half-written
  # one, and a worker write raises.
  module Global
    module_function

    # Deep-freezes +value+ so worker Ractors may read it. A shallow
    # freeze is not enough: every object in the graph must be
    # shareable.
    def freeze(value)
      defined?(Ractor) ? Ractor.make_shareable(value) : value.freeze
    end

    # Publishes +value+ under +key+ for every Ractor; returns the
    # value. Main Ractor only.
    def publish(key, value)
      unless main?
        raise Error, "chemomer: global content is published from the main Ractor only"
      end

      @store = freeze(store.merge(key => freeze(value)))
      value
    end

    # The published value under +key+, or nil when nothing was
    # published.
    def [](key)
      store[key]
    end

    # True on the main Ractor — the only one allowed to publish.
    def main?
      !defined?(Ractor) || Ractor.current == Ractor.main
    end

    def store
      @store ||= freeze({})
    end
    private_class_method :store
  end
end
