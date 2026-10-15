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

    it "registers concrete subclasses via softmap" do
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

    it "should throw on subclass get" do
      expect_raises Radbas::Container::SubClassAccessException do
        container = TestContainer.new
        container.get(SubService)
      end
    end

    it "should throw on circular reference" do
      expect_raises Radbas::Container::CircularReferenceException do
        container = TestContainer.new
        container.get(CircularService)
      end
    end
  end
end
