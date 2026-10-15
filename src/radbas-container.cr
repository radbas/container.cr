abstract class Radbas::Container
  VERSION = "0.4.0"

  # raised when a service depends on itself while being resolved
  class CircularReferenceException < ::RuntimeError; end

  # raised when get is called with an unregistered subclass of a registered service
  class SubClassAccessException < ::RuntimeError; end

  # registrations, keyed by container type
  private AUTOWIRE = {} of Nil => Nil
  private ENTRIES  = {} of Nil => Nil

  # guards service creation, reentrant so nested resolution in the same fiber works
  @__mutex = Mutex.new(:reentrant)

  # the container itself can always be resolved
  def get(id : Container.class) : self
    self
  end

  # register autowire namespaces
  private macro autowire(*namespaces)
    {% AUTOWIRE[@type] = [] of Nil unless AUTOWIRE[@type] %}
    {% for ns in namespaces %}
      {% raise "[container:autowire] #{ns} is not a valid path" unless ns.is_a?(Path) %}
      {% resolved_namespace = ns.resolve? %}
      {% raise "[container:autowire] #{ns} could not be resolved, did you require it?" unless resolved_namespace %}
      {% AUTOWIRE[@type] << resolved_namespace.name.stringify %}
    {% end %}
  end

  # register a container entry
  private macro register(entry, params = nil, factory = nil, public = false)
    {% raise "[container:register] #{entry} is not a valid path" unless entry.is_a?(Path) %}
    {% resolved_entry = entry.resolve? %}
    {% raise "[container:register] #{entry} could not be resolved, did you require it?" unless resolved_entry %}
    {% raise "[container:register] params for #{resolved_entry} must be a named Tuple" if !params.nil? && !params.is_a?(NamedTupleLiteral) %}
    {% raise "[container:register] #{resolved_entry} can not have both params and factory" if !params.nil? && !factory.nil? %}
    {% raise "[container:register] abstract #{resolved_entry} must be registered with a factory" if resolved_entry.abstract? && factory.nil? %}
    {% raise "[container:register] factory for #{resolved_entry} must be a valid call or proc" if !factory.nil? && !(factory.is_a?(Call) || factory.is_a?(ProcLiteral)) %}
    {% ENTRIES[@type] = {} of Nil => Nil unless ENTRIES[@type] %}
    {% ENTRIES[@type][resolved_entry] = {params: params, factory: factory, public: public} %}
  end

  # register all children of an abstract parent class
  private macro softmap(parent, params = nil, public = false)
    {% raise "[container:softmap] #{parent} is not a valid path" unless parent.is_a?(Path) %}
    {% resolved_parent = parent.resolve? %}
    {% raise "[container:softmap] #{parent} could not be resolved, did you require it?" unless resolved_parent %}
    {% raise "[container:softmap] #{resolved_parent} must be abstract" unless resolved_parent.abstract? %}
    {% raise "[container:softmap] params for #{resolved_parent} must be a named Tuple" if !params.nil? && !params.is_a?(NamedTupleLiteral) %}
    {% ENTRIES[@type] = {} of Nil => Nil unless ENTRIES[@type] %}
    {% for entry in resolved_parent.all_subclasses.select { |cls| cls.class? && !cls.abstract? } %}
      {% ENTRIES[@type][entry] = {params: params, factory: nil, public: public} unless ENTRIES[@type][entry] %}
    {% end %}
  end

  # build every container subclass once all types are known
  macro inherited
    macro finished
      __build
    end
  end

  # build entries of the current container
  private macro __build
    {% ENTRIES[@type] = {} of Nil => Nil unless ENTRIES[@type] %}
    {% entries = ENTRIES[@type] %}

    # entries and autowire namespaces of parent containers
    {% inherited_entries = {} of Nil => Nil %}
    {% namespaces = AUTOWIRE[@type] || [] of Nil %}
    {% for ancestor in @type.ancestors %}
      {% if ENTRIES[ancestor] %}
        {% for entry, config in ENTRIES[ancestor] %}
          {% inherited_entries[entry] = config unless inherited_entries[entry] %}
        {% end %}
      {% end %}
      {% namespaces += AUTOWIRE[ancestor] if AUTOWIRE[ancestor] %}
    {% end %}

    # entries autowired below are appended and visited by this loop as well
    {% for entry, config in entries %}

      {% params = config[:params] %}
      {% factory = config[:factory] %}
      {% public = config[:public] %}

      {% new_args = [] of Nil %}

      {% unless factory %}

        # use the constructor of the entry or its nearest ancestor
        {% init_func = nil %}
        {% for type in [entry] + entry.ancestors %}
          {% init_func = type.methods.find(&.name.==("initialize")) unless init_func %}
        {% end %}
        {% init_args = init_func ? init_func.args : [] of Nil %}

        # every param must match a constructor argument
        {% if params %}
          {% for key in params.keys %}
            {% raise "[container:build] unknown param #{key} for #{entry}" unless init_args.any?(&.name.==(key)) %}
          {% end %}
        {% end %}

        # resolve a value for each constructor argument
        {% for arg in init_args %}
          {% has_default = !arg.default_value.is_a?(Nop) %}
          {% value = nil %}

          {% if params && !params[arg.name].nil? %}
            {% value = params[arg.name] %}
          {% else %}
            {% restriction = arg.restriction %}
            {% dep = nil %}

            {% if restriction.is_a?(Path) %}
              {% dep = restriction.resolve? %}
              {% raise "[container:build] dependency #{restriction} of #{entry} could not be resolved, did you require it?" unless dep %}
            {% elsif restriction.is_a?(Union) %}
              # nilable dependency, e.g. `Foo?`
              {% types = restriction.types.reject { |type| type.resolve? == Nil } %}
              {% dep = types[0].resolve? if types.size == 1 && types[0].is_a?(Path) %}
            {% end %}

            {% if dep && @type <= dep %}
              # inject the container itself
              {% value = "self".id %}
            {% elsif dep && (entries[dep] || inherited_entries[dep]) %}
              # inject a registered entry
              {% value = "_#{dep.name.gsub(/[^\w]/, "_").id}".id %}
            {% elsif has_default %}
              # leave the default value to the constructor
            {% elsif dep %}
              # autowire the dependency if it is inside an autowire namespace
              {% raise "[container:build] autowired #{dep} of #{entry} must not be abstract" if dep.abstract? %}
              {% dep_name = dep.name.stringify %}
              {% autowire = namespaces.any? { |namespace| dep_name == namespace || dep_name.starts_with?(namespace + "::") } %}
              {% raise "[container:build] #{entry} uses #{dep} which is neither registered nor in autowire path" unless autowire %}
              {% entries[dep] = {params: nil, factory: nil, public: false} %}
              {% value = "_#{dep.name.gsub(/[^\w]/, "_").id}".id %}
            {% else %}
              {% raise "[container:build] unable to resolve param < #{arg.name} : #{restriction} > for #{entry}" %}
            {% end %}
          {% end %}

          # arguments without value keep their default
          {% new_args << "#{arg.name}: #{value}".id unless value.nil? %}
        {% end %}
      {% end %}

      {% entry_name = "_#{entry.name.gsub(/[^\w]/, "_").id}" %}

      # cached instance and circular reference flag
      @{{ entry_name.id }} : {{ entry.id }}?
      @{{ entry_name.id }}_resolving = false

      # lazily create the instance once, other fibers wait for it
      private def {{ entry_name.id }} : {{ entry.id }}
        if entry = @{{ entry_name.id }}
          return entry
        end
        @__mutex.synchronize do
          if entry = @{{ entry_name.id }}
            return entry
          end
          raise CircularReferenceException.new "[container:get] circular reference detected for {{ entry.id }}" if @{{ entry_name.id }}_resolving
          @{{ entry_name.id }}_resolving = true
          begin
            {% if factory.is_a?(ProcLiteral) %}
              @{{ entry_name.id }} = {{ factory.id }}.call
            {% elsif factory %}
              @{{ entry_name.id }} = {{ factory.id }}
            {% else %}
              @{{ entry_name.id }} = {{ entry.id }}.new({{ new_args.splat }})
            {% end %}
          ensure
            @{{ entry_name.id }}_resolving = false
          end
        end
      end

      # get overload for the entry, protected unless registered as public
      {% unless public %} protected {% end %} def get(id : {{ entry.id }}.class) : {{ entry.id }}
        raise SubClassAccessException.new "[container:get] trying to get {{ entry.id }} with subclass #{id}, did you forget to register it?" unless id == {{ entry.id }}
        {{ entry_name.id }}
      end

    {% end %}
  end
end
