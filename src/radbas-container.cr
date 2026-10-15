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
    {% raise "[container:register] #{entry} is not a valid path" unless entry.is_a?(Path) || entry.is_a?(Generic) %}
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
    {% for entry in resolved_parent.all_subclasses.select { |cls| cls.class? && !cls.abstract? && cls.type_vars.empty? } %}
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
        {% init_type = nil %}
        {% init_funcs = [] of Nil %}
        {% for type in [entry] + entry.ancestors %}
          {% unless init_type %}
            {% funcs = type.methods.select(&.name.==("initialize")) %}
            {% unless funcs.empty? %}
              {% init_type = type %}
              {% init_funcs = funcs %}
            {% end %}
          {% end %}
        {% end %}
        {% raise "[container:build] #{entry} has multiple constructors, register it with a factory" if init_funcs.size > 1 %}
        {% init_args = init_funcs.empty? ? [] of Nil : init_funcs[0].args %}

        # every param must match a constructor argument
        {% if params %}
          {% for key in params.keys %}
            {% raise "[container:build] unknown param #{key} for #{entry}" unless init_args.any?(&.name.==(key)) %}
          {% end %}
        {% end %}

        # type vars of a generic constructor type, e.g. T => Int32
        {% type_vars = {} of Nil => Nil %}
        {% if init_type && !init_type.type_vars.empty? %}
          {% generic_type = parse_type("::" + init_type.name(generic_args: false).stringify).resolve %}
          {% for name, index in generic_type.type_vars %}
            {% type_vars[name.stringify] = init_type.type_vars[index] %}
          {% end %}
        {% end %}

        # namespaces to resolve relative types from, outermost first
        {% scopes = [] of Nil %}
        {% if init_type %}
          {% scope = "" %}
          {% for part in init_type.name(generic_args: false).stringify.split("::") %}
            {% scope = scope + "::" + part %}
            {% scopes << scope %}
          {% end %}
        {% end %}

        # resolve a value for each constructor argument
        {% for arg in init_args %}
          {% has_default = !arg.default_value.is_a?(Nop) %}
          {% has_value = false %}
          {% value = nil %}

          {% if params && params.keys.any?(&.==(arg.name)) %}
            {% has_value = true %}
            {% value = params[arg.name] %}
          {% else %}
            {% restriction = arg.restriction %}

            # nilable dependency, e.g. `Foo?`
            {% candidate = restriction %}
            {% if restriction.is_a?(Union) %}
              {% types = restriction.types.reject { |type| type.is_a?(Path) && type.resolve? == Nil } %}
              {% candidate = types.size == 1 ? types[0] : nil %}
            {% end %}

            # resolve the type like the constructor would, innermost namespace wins
            {% dep = nil %}
            {% if candidate.is_a?(Path) && candidate.names.size == 1 && type_vars[candidate.names[0].stringify] %}
              {% dep = type_vars[candidate.names[0].stringify] %}
            {% elsif candidate.is_a?(Path) || candidate.is_a?(Generic) %}
              {% dep = candidate.resolve? %}
              {% if candidate.is_a?(Path) && !candidate.global? %}
                {% for scope in scopes %}
                  {% scoped = parse_type(scope + "::" + candidate.stringify).resolve? %}
                  {% dep = scoped if scoped %}
                {% end %}
              {% end %}
            {% end %}

            {% if dep && @type <= dep %}
              # inject the container itself
              {% has_value = true %}
              {% value = "self".id %}
            {% elsif dep && (entries[dep] || inherited_entries[dep]) %}
              # inject a registered entry
              {% has_value = true %}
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
              {% has_value = true %}
              {% value = "_#{dep.name.gsub(/[^\w]/, "_").id}".id %}
            {% elsif candidate %}
              {% raise "[container:build] dependency #{restriction} of #{entry} could not be resolved, did you require it?" %}
            {% else %}
              {% raise "[container:build] unable to resolve param < #{arg.name} : #{restriction} > for #{entry}" %}
            {% end %}
          {% end %}

          # arguments without value keep their default
          {% new_args << "#{arg.name}: #{value}".id if has_value %}
        {% end %}
      {% end %}

      {% entry_name = "_#{entry.name.gsub(/[^\w]/, "_").id}" %}

      # cached instance and circular reference flag
      @{{ entry_name.id }} : {{ entry.id }}?
      @{{ entry_name.id }}_resolving = false

      # lazily create the instance once, other fibers wait for it
      # always locked, so threads never see a partially published instance
      private def {{ entry_name.id }} : {{ entry.id }}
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
