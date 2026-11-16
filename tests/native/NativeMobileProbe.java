import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.vm.JavaFunction;
import zombie.Lua.LuaManager;
import zombie.Lua.LuaEventManager;
import zombie.inventory.InventoryItem;
import zombie.inventory.ItemContainer;
import zombie.inventory.types.InventoryContainer;
import zombie.iso.IsoCell;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoObject;
import zombie.iso.objects.IsoDeadBody;
import zombie.iso.objects.IsoWorldInventoryObject;
import zombie.vehicles.BaseVehicle;
import zombie.vehicles.VehiclePart;

public final class NativeMobileProbe {
    private static IsoDeadBody corpse(IsoGridSquare square) {
        var corpse = new IsoDeadBody((IsoCell) null);
        corpse.setSquare(square);
        corpse.setCurrent(square);
        corpse.setContainer(new ItemContainer("inventorymale", square, corpse));
        square.getStaticMovingObjects().add(corpse);
        return corpse;
    }

    public static void main(String[] args) throws Exception {
        zombie.core.random.RandStandard.INSTANCE.init();
        zombie.core.random.RandLua.INSTANCE.init();
        zombie.ZomboidFileSystem.instance.init();
        LuaManager.init();
        LuaManager.thread.debugOwnerThread = Thread.currentThread();
        var square = new IsoGridSquare(null, null, 100, 200, 0);
        var vehicle = new BaseVehicle(null);
        vehicle.setSquare(square);
        vehicle.setCurrent(square);
        vehicle.setMovingSquare(square);
        var part = new VehiclePart(vehicle);
        var vehicleContainer = new ItemContainer("TruckBed", square, vehicle);
        part.setItemContainer(vehicleContainer);
        vehicle.getParts().add(part);
        var corpse = new IsoDeadBody[] {corpse(square)};
        var unrelatedCorpse = corpse(new IsoGridSquare(null, null, 101, 200, 0));
        var bag = new InventoryContainer("Base", "Bag", "Bag", "");
        var worldBag = new IsoWorldInventoryObject(null, square, 0.5f, 0.5f, 0f);
        worldBag.item = bag;
        bag.setWorldItem(worldBag);
        square.getObjects().add(worldBag);
        square.getWorldObjects().add(worldBag);
        var fixture = new IsoObject();
        fixture.setSquare(square);
        fixture.setContainer(new ItemContainer("crate", square, fixture));
        square.getObjects().add(fixture);
        for (var container : new ItemContainer[] {vehicleContainer, corpse[0].getContainer(), bag.getInventory(), fixture.getContainer()}) {
            container.getItems().add(new InventoryItem("Base", "Hammer", "Hammer", ""));
            var nested = new InventoryContainer("Base", "NestedBag", "NestedBag", "");
            nested.getInventory().getItems().add(new InventoryItem("Base", "Secret", "Secret", ""));
            container.getItems().add(nested);
        }
        LuaManager.env.rawset("nativeVehicle", vehicle);
        LuaManager.env.rawset("nativeVehicleContainer", vehicleContainer);
        LuaManager.env.rawset("nativeUnrelatedMobileContainer", unrelatedCorpse.getContainer());
        LuaManager.env.rawset("nativeCorpse", corpse[0]);
        LuaManager.env.rawset("nativeCorpseContainer", corpse[0].getContainer());
        LuaManager.env.rawset("nativeBag", bag);
        LuaManager.env.rawset("nativeWorldBag", worldBag);
        LuaManager.env.rawset("nativeBagContainer", bag.getInventory());
        LuaManager.env.rawset("nativeFixture", fixture);
        LuaManager.env.rawset("nativeFixtureContainer", fixture.getContainer());
        LuaManager.env.rawset("nativeSquare", square);
        LuaManager.env.rawset("nativeMobileMembership", (JavaFunction) (frame, count) -> {
            if (Boolean.TRUE.equals(frame.get(0))) {
                vehicle.setMovingSquare(square);
                if (!square.getStaticMovingObjects().contains(corpse[0])) square.getStaticMovingObjects().add(corpse[0]);
                if (!square.getWorldObjects().contains(worldBag)) square.getWorldObjects().add(worldBag);
                if (!square.getObjects().contains(worldBag)) square.getObjects().add(worldBag);
                if (!square.getObjects().contains(fixture)) square.getObjects().add(fixture);
            } else {
                vehicle.setMovingSquare(null);
                square.getStaticMovingObjects().remove(corpse[0]);
                square.getWorldObjects().remove(worldBag);
                square.getObjects().remove(worldBag);
                square.getObjects().remove(fixture);
            }
            return 0;
        });
        LuaManager.env.rawset("nativeReloadMobileSquare", (JavaFunction) (frame, count) -> {
            LuaEventManager.triggerEvent("LoadGridsquare", square);
            return 0;
        });
        LuaManager.env.rawset("nativeReplaceCorpse", (JavaFunction) (frame, count) -> {
            LuaEventManager.triggerEvent("OnObjectAboutToBeRemoved", corpse[0]);
            square.getStaticMovingObjects().remove(corpse[0]);
            corpse[0] = corpse(square);
            corpse[0].getContainer().getItems().add(new InventoryItem("Base", "Nails", "Nails", ""));
            LuaManager.env.rawset("nativeCorpse", corpse[0]);
            LuaManager.env.rawset("nativeCorpseContainer", corpse[0].getContainer());
            LuaEventManager.triggerEvent("OnObjectAdded", corpse[0]);
            return 0;
        });
        System.out.println("SCOPE controlled public native constructors and square collection membership; world bag uses public item linkage without texture initialization; no gameplay, physics, network synchronization or fake live flags");
        System.out.println("NATIVE_VERSION " + zombie.core.Core.getInstance().getGameAndBuildVersion());
        LuaManager.env.rawset("nativeRecord", (JavaFunction) (frame, count) -> {
            System.out.println(frame.get(0));
            return 0;
        });
        Path moduleRoot = Path.of(args[0]).toAbsolutePath().normalize();
        Map<String, Object> modules = new HashMap<>();
        LuaManager.env.rawset("require", (JavaFunction) (frame, count) -> {
            String name = (String) frame.get(0);
            if (!modules.containsKey(name)) {
                Path source = moduleRoot.resolve(name + ".lua").normalize();
                if (!source.startsWith(moduleRoot)) throw new IllegalArgumentException("Module outside root");
                try {
                    Object value = LuaManager.thread.call(LuaCompiler.loadstring(Files.readString(source), name, LuaManager.env), new Object[0]);
                    modules.put(name, value == null ? Boolean.TRUE : value);
                } catch (java.io.IOException failure) {
                    throw new IllegalArgumentException("Cannot load module " + name, failure);
                }
            }
            return frame.push(modules.get(name));
        });
        Object[] result = LuaManager.thread.pcall(LuaCompiler.loadstring(Files.readString(Path.of(args[1])), "native-mobile-consumer", LuaManager.env), new Object[0]);
        System.out.println("RESULT " + Arrays.deepToString(result));
        if (result.length == 0 || !Boolean.TRUE.equals(result[0])) System.exit(1);
    }
}
