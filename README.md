# Container.cr

[![CI](https://github.com/radbas/container.cr/actions/workflows/ci.yml/badge.svg)](https://github.com/radbas/container.cr/actions/workflows/ci.yml)

Simple and small DI Container.

## Installation

1. Add the dependency to your `shard.yml`:

   ```yaml
   dependencies:
     radbas-container:
       github: radbas/container.cr
       version: ~> 1.0
   ```

2. Run `shards install`

## Usage

Extend the abstract `Radbas::Container` class and register/autowire your services:

```crystal
require "radbas-container"

class MyService
  def initialize(
    @dep : DependencyService,
  ); end
end

class MyContainer < Radbas::Container
  # autowire does let you register namespaces
  # from which classes get resolved automatically
  autowire(MyApp, CustomNamespace)

  # register_subclasses registers all concrete subclasses of a given abstract class
  register_subclasses(MyAbstractClass, public: false)

  # register a single service
  register(DependencyService)

  # a factory can be used for setup
  register(MyService, factory: -> {
    # you can call get inside a factory to resolve dependencies
    MyService.new(get(DependencyService))
  }, public: true)

  # or: params can be used to configure constructor params
  # register(MyService, params: {dep: get(DependencyService)})
end
```

By default, all registered services are `private`. Normally you would register a single class as a `public` entrypoint and call `get` on the container:

```crystal
class MyContainer < Radbas::Container
  register(MyApplication, public: true)
end

container = MyContainer.new
app = container.get(MyApplication)
app.run
# ...
```

### Behaviour

- Services are created lazily on the first `get` and then reused: every container instance holds one instance per service. Resolving is fiber-safe.
- Creating services is guarded by one lock per container instance. A constructor or factory must not wait for another fiber that resolves from the same container, that would deadlock. Circular dependencies are detected within a single fiber.
- Registrations belong to the container class they are made in. A container inheriting from another container can use and override the registrations of its parent. Explicit `register` calls, own or inherited, take precedence over `register_subclasses`.
- Constructor arguments with a default value keep it unless their type is registered, autowiring never replaces a default. Nilable arguments (`dep : Foo? = nil`) receive `Foo` if it is registered.
- Generic services can be registered (`register(Repository(User))`); type vars in their constructor resolve to the actual types.
- Services with multiple `initialize` overloads, or with a typed splat argument (`*deps : Foo`), must be registered with a factory.
- Structs can be registered, but `get` returns a copy of the cached value.
- The container itself can be injected (`@container : MyContainer`), and `get(Radbas::Container)` returns the container itself.
- Configuration errors (unresolvable types, missing registrations, abstract types without factory) are reported at compile time, as is calling `get` with a type that is not registered or not public.
- At runtime, `get` raises a subclass of `Radbas::Container::Error`:
  - `Radbas::Container::CircularDependencyError` when a service depends on itself (directly or indirectly)
  - `Radbas::Container::SubclassAccessError` when called with an unregistered subclass of a registered service

## Development

```sh
shards install
mkdir -p bin && crystal build -o bin/ameba lib/ameba/bin/ameba.cr
crystal spec
crystal tool format --check
bin/ameba
```

## Contributing

1. Fork it (<https://github.com/radbas/container.cr/fork>)
2. Create your feature branch (`git checkout -b my-new-feature`)
3. Commit your changes (`git commit -am 'Add some feature'`)
4. Push to the branch (`git push origin my-new-feature`)
5. Create a new Pull Request

## Contributors

- [Johannes Rabausch](https://github.com/jrabausch) - creator and maintainer
