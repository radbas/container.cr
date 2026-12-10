# A small dependency injection container, wired at compile time.
#
# Extend `Radbas::Container` and register services in the class body:
#
# ```
# class MyContainer < Radbas::Container
#   # resolve every class inside these namespaces automatically
#   autowire(MyApp, CustomNamespace)
#
#   # register all concrete subclasses of an abstract class
#   register_subclasses(MyApp::Handler, public: true)
#
#   # register a single service, constructor dependencies are injected
#   register(DependencyService)
#
#   # set constructor arguments explicitly, `get` resolves other entries
#   register(MyService, params: {dep: get(DependencyService), name: "my"})
#
#   # or build the service yourself with a call or proc
#   register(OtherService, factory: -> { OtherService.new(get(DependencyService)) })
#
#   # public entries can be fetched from outside the container
#   register(MyApplication, public: true)
# end
#
# MyContainer.new.get(MyApplication).run
# ```
#
# Registration macros:
#
# - `register(Type, params: NamedTuple?, factory: Call | Proc?, public: Bool = false)` registers *Type*.
#   *params* and *factory* are mutually exclusive, abstract types need a *factory*.
# - `autowire(*namespaces)` lets dependencies inside the given namespaces be registered on first use.
# - `register_subclasses(AbstractType, params: NamedTuple?, public: Bool = false)` registers every concrete,
#   non-generic subclass of *AbstractType*. Explicit `register` calls, own or inherited, take precedence.
#
# Services are created lazily on the first `get` and then cached, so every container
# instance holds exactly one instance per service. Configuration errors are reported at compile time.
abstract class Radbas::Container
  VERSION = "1.0.1"

  # Base class of all errors raised by the container.
  class Error < ::Exception; end

  # Raised when a service depends on itself while being resolved.
  class CircularDependencyError < Error; end

  # Raised when `get` is called with an unregistered subclass of a registered service.
  class SubclassAccessError < Error; end

  # registrations, keyed by container type
  private AUTOWIRE   = {} of Nil => Nil
  private ENTRIES    = {} of Nil => Nil
  private SUBCLASSES = {} of Nil => Nil

  # generated method names, keyed by entry type and shared by all containers
  private NAMES = {} of Nil => Nil

  # guards service creation, reentrant so nested resolution in the same fiber works
  @__mutex = Mutex.new(:reentrant)

  # Returns the container itself when *id* is the container class or one of its ancestors.
  #
  # Registered services have their own, more specific overload. Any other type
  # is reported at compile time.
  def get(id : T.class) forall T
    {% if @type <= T && T <= ::Radbas::Container %}
      self
    {% else %}
      {% raise "[container:get] #{T} is not registered in #{@type}" %}
    {% end %}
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
    {% raise "[container:register] factory proc for #{resolved_entry} must not take arguments" if factory.is_a?(ProcLiteral) && !factory.args.empty? %}
    {% ENTRIES[@type] = {} of Nil => Nil unless ENTRIES[@type] %}
    {% ENTRIES[@type][resolved_entry] = {params: params, factory: factory, public: public, explicit: true, autowired: false} %}
  end

  # register all children of an abstract parent class, expanded in __build once all subclasses are known
  private macro register_subclasses(parent, params = nil, public = false)
    {% raise "[container:register_subclasses] #{parent} is not a valid path" unless parent.is_a?(Path) %}
    {% resolved_parent = parent.resolve? %}
    {% raise "[container:register_subclasses] #{parent} could not be resolved, did you require it?" unless resolved_parent %}
    {% raise "[container:register_subclasses] #{resolved_parent} must be abstract" unless resolved_parent.abstract? %}
    {% raise "[container:register_subclasses] params for #{resolved_parent} must be a named Tuple" if !params.nil? && !params.is_a?(NamedTupleLiteral) %}
    {% SUBCLASSES[@type] = [] of Nil unless SUBCLASSES[@type] %}
    {% SUBCLASSES[@type] << {parent: resolved_parent, params: params, public: public} %}
  end

  # :nodoc:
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

    # entries and autowire namespaces of parent containers, the nearest ancestor wins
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

    # subclasses of registered abstract parents, explicit registrations (own or inherited) win
    {% for group in SUBCLASSES[@type] || [] of Nil %}
      {% for entry in group[:parent].all_subclasses.select { |cls| cls.class? && !cls.abstract? && cls.type_vars.empty? } %}
        {% inherited = inherited_entries[entry] %}
        {% unless entries[entry] || (inherited && inherited[:explicit]) %}
          {% entries[entry] = {params: group[:params], factory: nil, public: group[:public], explicit: false, autowired: false} %}
        {% end %}
      {% end %}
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

        # an untyped splat (or bare `*`) collects nothing, arguments after it are passed by name
        {% splat_index = init_funcs.empty? ? nil : init_funcs[0].splat_index %}

        # every param must match a constructor argument
        {% if params %}
          {% for key in params.keys %}
            {% raise "[container:build] unknown param #{key} for #{entry}" unless init_args.any?(&.name.==(key)) %}
            {% raise "[container:build] param #{key} of #{entry} is a splat, register it with a factory" if splat_index != nil && init_args[splat_index].name == key %}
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
        {% for arg, arg_index in init_args %}
          {% has_default = !arg.default_value.is_a?(Nop) %}
          {% has_value = false %}
          {% value = nil %}
          {% inject = nil %}

          {% if arg_index == splat_index %}
            # nothing to pass for the splat, a typed splat needs at least one value
            {% raise "[container:build] #{entry} has a typed splat argument *#{arg.name}, register it with a factory" unless arg.restriction.is_a?(Nop) %}
          {% elsif params && params.keys.any?(&.==(arg.name)) %}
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
            # for a generic, its name and type args are resolved one by one
            {% dep = nil %}
            {% if candidate.is_a?(Path) || candidate.is_a?(Generic) %}
              {% parts = candidate.is_a?(Generic) ? [candidate.name] + candidate.type_vars : [candidate] %}
              {% resolved_parts = [] of Nil %}
              {% for part in parts %}
                {% resolved_part = nil %}
                {% if part.is_a?(Path) && part.names.size == 1 && type_vars[part.names[0].stringify] %}
                  {% resolved_part = type_vars[part.names[0].stringify] %}
                {% elsif part.is_a?(Path) || part.is_a?(Generic) %}
                  {% resolved_part = part.resolve? %}
                  {% if part.is_a?(Path) && !part.global? %}
                    {% for scope in scopes %}
                      {% scoped = parse_type(scope + "::" + part.stringify).resolve? %}
                      {% resolved_part = scoped if scoped %}
                    {% end %}
                  {% end %}
                {% end %}
                {% resolved_parts << resolved_part %}
              {% end %}

              {% if candidate.is_a?(Path) %}
                {% dep = resolved_parts[0] %}
              {% else %}
                {% if resolved_parts.all?(&.is_a?(TypeNode)) %}
                  {% type_args = resolved_parts[1..].map { |type| name = type.name.stringify; name.starts_with?("(") ? name : "::" + name } %}
                  {% dep = parse_type("::" + resolved_parts[0].name(generic_args: false).stringify + "(" + type_args.join(", ") + ")").resolve? %}
                {% end %}
                {% dep = candidate.resolve? unless dep %}
              {% end %}
            {% end %}

            # autowired entries never replace a default value
            {% registered = dep && (entries[dep] || inherited_entries[dep]) %}

            {% if dep && dep <= ::Radbas::Container && @type <= dep %}
              # inject the container itself
              {% has_value = true %}
              {% value = "self".id %}
            {% elsif registered && !(has_default && registered[:autowired]) %}
              # inject a registered entry
              {% inject = dep %}
            {% elsif has_default %}
              # leave the default value to the constructor
            {% elsif dep %}
              # autowire the dependency if it is inside an autowire namespace
              {% dep_name = dep.name.stringify %}
              {% autowire = namespaces.any? { |namespace| dep_name == namespace || dep_name.starts_with?(namespace + "::") } %}
              {% raise "[container:build] #{entry} uses #{dep} which is neither registered nor in autowire path" unless autowire %}
              {% raise "[container:build] autowired #{dep} of #{entry} must not be abstract" if dep.abstract? %}
              {% entries[dep] = {params: nil, factory: nil, public: false, explicit: false, autowired: true} %}
              {% inject = dep %}
            {% elsif candidate %}
              {% raise "[container:build] dependency #{restriction} of #{entry} could not be resolved, did you require it?" %}
            {% else %}
              {% raise "[container:build] unable to resolve param < #{arg.name} : #{restriction} > for #{entry}" %}
            {% end %}
          {% end %}

          # an index keeps names unique, e.g. for Foo::Bar and Foo__Bar
          {% if inject %}
            {% NAMES[inject] = "__#{NAMES.size}_#{inject.name.gsub(/[^\w]/, "_").id}" unless NAMES[inject] %}
            {% has_value = true %}
            {% value = NAMES[inject].id %}
          {% end %}

          # arguments without value keep their default
          {% new_args << "#{arg.name}: #{value}".id if has_value %}
        {% end %}
      {% end %}

      {% NAMES[entry] = "__#{NAMES.size}_#{entry.name.gsub(/[^\w]/, "_").id}" unless NAMES[entry] %}
      {% entry_name = NAMES[entry] %}

      # cached instance and circular dependency flag
      @{{ entry_name.id }} : {{ entry.id }}?
      @{{ entry_name.id }}_resolving = false

      # lazily create the instance once, other fibers wait for it
      # always locked, so threads never see a partially published instance
      private def {{ entry_name.id }} : {{ entry.id }}
        @__mutex.synchronize do
          if entry = @{{ entry_name.id }}
            return entry
          end
          raise CircularDependencyError.new "[container:get] circular dependency detected for {{ entry.id }}" if @{{ entry_name.id }}_resolving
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
        raise SubclassAccessError.new "[container:get] trying to get {{ entry.id }} with subclass #{id}, did you forget to register it?" unless id == {{ entry.id }}
        {{ entry_name.id }}
      end

    {% end %}
  end
end
