require "./spec_helper"

describe Radbas::Container do
  it "has a version matching shard.yml" do
    shard = YAML.parse(File.read(File.join(__DIR__, "..", "shard.yml")))
    Radbas::Container::VERSION.should eq shard["version"].as_s
  end

  describe "#get" do
    it "can get self" do
      container = TestContainer.new
      entry = container.get(Radbas::Container)
      entry.should eq container
    end

    it "resolves registered services" do
      container = TestContainer.new
      service = container.get(TestService)
      service.should be_a TestService
      service.priv.should be_a PrivateService
    end

    it "returns the same instance on repeated calls" do
      container = TestContainer.new
      container.get(TestService).should be container.get(TestService)
    end

    it "returns different instances for different containers" do
      TestContainer.new.get(TestService).should_not be TestContainer.new.get(TestService)
    end

    it "resolves dependencies from multiple autowire namespaces" do
      container = TestContainer.new
      service = container.get(MultiAutowireService)
      service.other.should be_a OtherModule::OtherAutoService
    end

    it "keeps default values for unregistered dependencies" do
      container = TestContainer.new
      container.get(MultiAutowireService).timeout.should eq 5.seconds
    end

    it "uses params for constructor arguments" do
      container = TestContainer.new
      service = container.get(ConfigService)
      service.name.should eq "test"
      service.port.should eq 80
    end

    it "resolves container entries in params" do
      container = TestContainer.new
      container.get(ParamService).dep.should be container.get(TestService).priv
    end

    it "uses a call as factory" do
      container = TestContainer.new
      container.get(CallFactoryService).source.should eq "call"
    end

    it "uses a proc as factory" do
      container = TestContainer.new
      container.get(ProcFactoryService).source.should eq "proc"
    end

    it "resolves abstract services registered with a factory" do
      container = TestContainer.new
      service = container.get(AbstractService)
      service.should be_a ConcreteService
      service.name.should eq "concrete"
    end

    it "registers concrete subclasses via register_subclasses" do
      container = TestContainer.new
      container.get(FooHandler).should be_a FooHandler
      container.get(BarHandler).should be_a BarHandler
    end

    it "can retry after a failing factory" do
      FlakyService.attempts = 0
      container = TestContainer.new
      expect_raises Exception, "flaky" do
        container.get(FlakyService)
      end
      container.get(FlakyService).should be_a FlakyService
    end

    it "resolves concurrent gets to the same instance" do
      container = TestContainer.new
      channel = Channel(SlowService | Exception).new
      2.times do
        spawn do
          channel.send container.get(SlowService)
        rescue ex
          channel.send ex
        end
      end
      first, second = channel.receive, channel.receive
      first.should be_a SlowService
      first.should be second
    end

    it "evaluates default values in the scope of the service" do
      container = TestContainer.new
      container.get(ConstantDefaultService).value.should eq 5
    end

    it "uses an inherited constructor" do
      container = TestContainer.new
      container.get(InheritedService).dep.should be container.get(TestService).priv
    end

    it "injects nilable dependencies when registered" do
      container = TestContainer.new
      service = container.get(NilableService)
      service.priv.should be container.get(TestService).priv
      service.missing.should be_nil
    end

    it "uses external argument names" do
      container = TestContainer.new
      service = container.get(ExternalNameService)
      service.dep.should be container.get(TestService).priv
      service.name.should eq "external"
    end

    it "injects the container itself" do
      container = TestContainer.new
      container.get(ContainerAwareService).container.should be container
    end

    it "resolves relative types from the namespace of the service" do
      container = TestContainer.new
      container.get(TestModule::RelativeService).auto.should be_a TestModule::AutoService
    end

    it "resolves generic services" do
      container = TestContainer.new
      container.get(Crate(Int32)).value.should eq 1
      container.get(CrateConsumer).crate.should be container.get(Crate(Int32))
    end

    it "resolves type vars of generic services" do
      container = TestContainer.new
      container.get(Crate(PrivateService)).value.should be container.get(TestService).priv
    end

    it "passes explicit nil params" do
      container = TestContainer.new
      container.get(NilParamService).name.should be_nil
    end

    it "registers subclasses defined after the container via register_subclasses" do
      TestContainer.new.get(LateHandler).should be_a LateHandler
    end

    it "keeps entries with similar names apart" do
      container = TestContainer.new
      container.get(Collision::Service).should be_a Collision::Service
      container.get(Collision__Service).should be_a Collision__Service
    end

    it "leaves untyped splat arguments empty" do
      TestContainer.new.get(SplatService).size.should eq 0
    end

    it "injects named arguments after a bare splat" do
      container = TestContainer.new
      container.get(NamedOnlyService).priv.should be container.get(TestService).priv
    end

    it "should throw on subclass get" do
      expect_raises Radbas::Container::SubclassAccessError do
        container = TestContainer.new
        container.get(SubService)
      end
    end

    it "should throw on circular dependency" do
      expect_raises Radbas::Container::CircularDependencyError do
        container = TestContainer.new
        container.get(CircularService)
      end
    end
  end

  describe "multiple containers" do
    it "keeps registrations per container" do
      TestContainer.new.get(ConfigService).name.should eq "test"
      OtherContainer.new.get(ConfigService).name.should eq "other"
    end

    it "resolves parent registrations in a child container" do
      container = ChildContainer.new
      container.get(ChildService).priv.should be container.get(TestService).priv
    end

    it "overrides parent registrations in a child container" do
      ChildContainer.new.get(ConfigService).name.should eq "child"
    end

    it "keeps explicit parent registrations over register_subclasses in a child" do
      LabeledChildContainer.new.get(LabeledHandler).label.should eq "parent"
    end
  end

  describe "default values" do
    it "are kept when the type is autowired before" do
      container = AutowiredFirstContainer.new
      container.get(DefaultLoggerService).logger.should_not be container.get(AutowiredLoggerService).logger
    end

    it "are kept when the type is autowired after" do
      container = DefaultFirstContainer.new
      container.get(DefaultLoggerService).logger.should_not be container.get(AutowiredLoggerService).logger
    end

    it "are replaced by registered entries" do
      container = RegisteredLoggerContainer.new
      container.get(DefaultLoggerService).logger.should be container.get(DefaultModule::Logger)
    end
  end

  describe "generics and namespaces" do
    it "resolves relative generic dependencies" do
      container = GenericContainer.new
      container.get(GenericModule::BoxConsumer).box.should be container.get(GenericModule::Box(GenericModule::Item))
    end

    it "resolves type vars inside generic dependencies" do
      container = GenericContainer.new
      container.get(GenericModule::Wrapper(GenericModule::Item)).box.should be container.get(GenericModule::Box(GenericModule::Item))
    end

    it "uses a constructor inherited from a generic ancestor" do
      GenericContainer.new.get(GenericModule::ItemRepository).serializer.should be_a GenericModule::Item
    end

    it "registers concrete subclasses of a generic abstract parent" do
      GenericContainer.new.get(GenericModule::StringHandler).should be_a GenericModule::StringHandler
    end

    it "prefers the innermost namespace for shadowed types" do
      GenericContainer.new.get(ShadowModule::Services::UserService).database.should be_a ShadowModule::Services::Database
    end
  end
end
