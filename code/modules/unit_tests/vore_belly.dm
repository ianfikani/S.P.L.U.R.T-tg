// SPLURT MODULAR EDIT START - Chomp/Vorestation port: vore unit tests
// Headless coverage for the vore belly system: insertion/exit, the four
// ported digest modes (Shrink/Grow/Size Steal/Egg), struggle mode
// transitions, audible struggles, auto-transfer, belly examine messages
// and the part-1 Drain/Heal regression surface.
//
// Designed for the CI integration-test harness (DreamDaemon + runtimestation,
// CIBUILDING + VORE_DEBUG): everything runs clientless off dummy mobs in the
// unit test room. Screenshots land in data/screenshots_new/ under CIBUILDING.
//
// Juke Build compiles maps in alphabetical order, so this map
// (code/modules/unit_tests/) is compiled BEFORE the modular vore trees —
// the #defines in modular_{zzplurt,zubbers}/code/datums/components/vore/
// _defines.dm are not visible here yet. Mirror the ones this suite needs
// under a VORE_TEST_ prefix; values must match the ported definitions.

#define VORE_TEST_DIGEST "Digest"
#define VORE_TEST_ABSORB "Absorb"
#define VORE_TEST_DRAIN "Drain"
#define VORE_TEST_HEAL "Heal"
#define VORE_TEST_SHRINK "Shrink"
#define VORE_TEST_GROW "Grow"
#define VORE_TEST_SIZE_STEAL "Size Steal"
#define VORE_TEST_EGG "Egg"
#define VORE_TEST_SOURCE "vore"
#define VORE_TEST_EGG_HATCH_TIME (5 *10)

/// A clientless listener that records everything shown to it via show_message(),
/// so audible-struggle behaviour can be asserted headlessly.
/mob/living/carbon/human/dummy/consistent/vore_listener
	/// Raw messages this listener was shown
	var/list/heard_messages = list()

/mob/living/carbon/human/dummy/consistent/vore_listener/show_message(msg, type, alt_msg, alt_type, avoid_highlighting = FALSE)
	heard_messages += msg
	return ..()

/// Shared setup/helpers for the vore belly tests. Abstract: the runner skips
/// paths where initial(abstract_type) == the path itself.
/datum/unit_test/vore_base
	abstract_type = /datum/unit_test/vore_base

	/// The predator (holds the vore component)
	var/mob/living/carbon/human/pred
	/// The prey (gets inserted into the belly)
	var/mob/living/carbon/human/prey
	/// The component on the predator
	var/datum/component/vore/vore_component
	/// The predator's default belly
	var/obj/vore_belly/belly

/// Builds pred + prey, attaches the vore component, creates the default belly
/// and returns the belly. Prey is NOT inserted yet.
/datum/unit_test/vore_base/proc/setup()
	pred = allocate(/mob/living/carbon/human/dummy/consistent)
	pred.real_name = "Vore Pred"
	pred.name = "Vore Pred"
	prey = allocate(/mob/living/carbon/human/dummy/consistent)
	prey.real_name = "Vore Prey"
	prey.name = "Vore Prey"

	vore_component = pred.AddComponent(/datum/component/vore)
	TEST_ASSERT_NOTNULL(vore_component, "AddComponent(/datum/component/vore) returned nothing")
	TEST_ASSERT_EQUAL(vore_component.parent, pred, "component parent")

	// Clientless dummy: load_vore_prefs() early-returns, so create the belly
	// the way load_bellies_from_prefs() would without saved prefs.
	vore_component.create_default_belly()
	TEST_ASSERT_NOTNULL(vore_component.selected_belly, "no selected belly after create_default_belly()")
	belly = vore_component.selected_belly
	TEST_ASSERT_EQUAL(length(vore_component.vore_bellies), 1, "vore_bellies count")
	return belly

/// Puts the prey into the belly and asserts the Entered() side effects.
/datum/unit_test/vore_base/proc/insert_prey()
	TEST_ASSERT_NOTNULL(belly, "belly not set up - call setup() first")
	prey.forceMove(belly)
	TEST_ASSERT_EQUAL(prey.loc, belly, "prey.loc after insertion")
	TEST_ASSERT_EQUAL(length(belly.contents), 1, "belly contents count")
	TEST_ASSERT(HAS_TRAIT(prey, TRAIT_FORCE_WHISPER), "prey should get TRAIT_FORCE_WHISPER inside a belly")
	TEST_ASSERT(vore_component.has_prey(), "component.has_prey() should be true")
	TEST_ASSERT_EQUAL(vore_component.count_prey(), 1, "component.count_prey()")

/// Drives the belly's digest mode manually for N ticks of `spt` seconds each,
/// the same way SSvore (2s wait) would. Deterministic, no real-time waiting.
/datum/unit_test/vore_base/proc/tick_belly(ticks, spt = 2)
	for(var/i in 1 to ticks)
		belly.digest_mode?.handle_belly(belly, spt)

/// Deterministic cleanup: drop the prey, qdel the component (which qdels every
/// belly exactly once through its QDEL_LAZYLIST) and drop our own refs, so no
/// belly dangles into create_and_destroy's garbage-collection audit.
/datum/unit_test/vore_base/proc/teardown()
	if(prey && istype(prey.loc, /obj/vore_belly))
		prey.forceMove(get_turf(pred))
	if(vore_component)
		qdel(vore_component)
		vore_component = null
	belly = null
	pred = null
	prey = null

/datum/unit_test/vore_base/proc/mode(mode_name)
	var/datum/digest_mode/DM = GLOB.digest_modes[mode_name]
	TEST_ASSERT_NOTNULL(DM, "GLOB.digest_modes missing entry '[mode_name]'")
	belly.digest_mode = DM
	return DM

// Baseline: insert + exit bookkeeping (traits, fullscreen, timer cleanup).
/datum/unit_test/vore_insert
	parent_type = /datum/unit_test/vore_base

/datum/unit_test/vore_insert/Run()
	var/datum/unit_test/vore_base/test = src
	test.setup()
	test.insert_prey()

	// Prey leaves by forceMove: Exited() should clean every trait we added.
	var/turf/T = get_turf(test.pred)
	test.prey.forceMove(T)
	TEST_ASSERT_NOTEQUAL(test.prey.loc, test.belly, "prey should be out of the belly")
	TEST_ASSERT(!HAS_TRAIT(test.prey, TRAIT_FORCE_WHISPER), "TRAIT_FORCE_WHISPER should be removed on exit")
	TEST_ASSERT(!HAS_TRAIT_FROM(test.prey, TRAIT_RESTRAINED, VORE_TEST_SOURCE), "no leftover restraint")
	TEST_ASSERT_EQUAL(length(test.belly.contents), 0, "belly should be empty after exit")
	TEST_ASSERT(!test.vore_component.has_prey(), "has_prey() false after exit")
	log_test("insert + exit: whisper trait, contents count and has_prey() all tracked correctly")
	test.teardown()

// Shrink: prey resize down to the belly target, then prove SSvore really
// drives the mode by watching one live tick do the same thing.
/datum/unit_test/vore_shrink
	parent_type = /datum/unit_test/vore_base

/datum/unit_test/vore_shrink/Run()
	var/datum/unit_test/vore_base/test = src
	test.setup()
	test.insert_prey()

	var/mob/living/prey = test.prey
	TEST_ASSERT_EQUAL(get_size(prey), RESIZE_NORMAL, "prey starts at normal size")
	test.belly.shrink_grow_size = 0.6
	test.mode(VORE_TEST_SHRINK)

	// 1.0 -> 0.6 at 0.01/tick = 40 ticks; run 60 for margin (clamped at target).
	test.tick_belly(60)
	var/size = get_size(prey)
	TEST_ASSERT(size <= 0.6001 && size >= 0.599, "prey should shrink to the 0.6 target, got [size]")
	log_test("shrink: prey [RESIZE_NORMAL] -> [size] over 60 belly ticks (target 0.6)")

	test_screenshot("prey_shrunk", test.get_flat_icon_for_all_directions(prey))

	// Prey at/below target stops shrinking.
	test.tick_belly(10)
	TEST_ASSERT_EQUAL(get_size(prey), size, "prey at target size should not keep shrinking")

	// Live SSvore tick: target just under current size, wait ~2.2s for one
	// SSvore process (wait = 2 SECONDS) and confirm the size moved.
	prey.update_size(RESIZE_NORMAL, size)
	test.belly.shrink_grow_size = 0.99
	sleep(45)
	var/live_size = get_size(prey)
	TEST_ASSERT(live_size < RESIZE_NORMAL && live_size > 0.9, "SSvore should drive shrink ticks, got [live_size] after sleep")
	log_test("shrink: live SSvore tick moved prey [RESIZE_NORMAL] -> [live_size]")
	test.teardown()

// Grow: prey resize up from tiny to the belly target.
/datum/unit_test/vore_grow
	parent_type = /datum/unit_test/vore_base

/datum/unit_test/vore_grow/Run()
	var/datum/unit_test/vore_base/test = src
	test.setup()
	test.insert_prey()

	var/mob/living/prey = test.prey
	prey.update_size(RESIZE_TINY, get_size(prey))
	TEST_ASSERT_EQUAL(get_size(prey), RESIZE_TINY, "prey set to tiny")
	test.belly.shrink_grow_size = 1.5
	test.mode(VORE_TEST_GROW)

	test.tick_belly(120)
	var/size = get_size(prey)
	TEST_ASSERT(size <= 1.5001 && size >= 1.499, "prey should grow to the 1.5 target, got [size]")
	log_test("grow: prey [RESIZE_TINY] -> [size] over 120 belly ticks (target 1.5)")
	test.teardown()

// Size Steal: prey shrink toward the target while the owner grows, both
// bounded by RESIZE_TINY/RESIZE_MACRO.
/datum/unit_test/vore_sizesteal
	parent_type = /datum/unit_test/vore_base

/datum/unit_test/vore_sizesteal/Run()
	var/datum/unit_test/vore_base/test = src
	test.setup()
	test.insert_prey()

	var/mob/living/prey = test.prey
	var/mob/living/pred = test.pred
	test.belly.shrink_grow_size = 0.9
	test.mode(VORE_TEST_SIZE_STEAL)

	test.tick_belly(60)
	var/prey_size = get_size(prey)
	var/pred_size = get_size(pred)
	TEST_ASSERT(prey_size <= 0.9001 && prey_size >= 0.899, "prey should shrink to 0.9, got [prey_size]")
	// Size steal is coupled (Vorestation bellymodes_datum_vr.dm sizesteal):
	// the pred gains size only while the prey is still above the target, so
	// it grows by exactly what the prey lost (~0.1 over the 10 stealing
	// ticks), not 60 ticks of independent growth. Upper bound carries the
	// float-dust headroom for one extra step.
	var/stolen = RESIZE_NORMAL - prey_size
	TEST_ASSERT(pred_size >= RESIZE_NORMAL + stolen - 0.001 && pred_size <= RESIZE_NORMAL + stolen + 0.021, "pred should have grown by the [stolen] stolen from the prey, got [pred_size]")
	log_test("size steal: prey [RESIZE_NORMAL] -> [prey_size], pred -> [pred_size] (stole [stolen]) over 60 belly ticks")

	test_screenshot("pred_grown", test.get_flat_icon_for_all_directions(pred))

	// Pred caps at RESIZE_MACRO.
	pred.update_size(RESIZE_MACRO, pred_size)
	prey.update_size(RESIZE_NORMAL, prey_size)
	test.tick_belly(200)
	TEST_ASSERT(get_size(pred) <= RESIZE_MACRO, "pred should cap at RESIZE_MACRO, got [get_size(pred)]")
	log_test("size steal: pred capped at RESIZE_MACRO ([get_size(pred)])")
	test.teardown()

// Egg: gestation timer elapses, prey is laid into a vore_egg at the owner's
// feet, and the egg can be hatched.
/datum/unit_test/vore_egg
	parent_type = /datum/unit_test/vore_base

/datum/unit_test/vore_egg/Run()
	var/datum/unit_test/vore_base/test = src
	test.setup()
	test.insert_prey()

	test.belly.egg_gestation = 20 // 10 belly ticks at spt=2
	test.belly.egg_name = "Test Egg"
	test.mode(VORE_TEST_EGG)

	test.tick_belly(11)

	var/obj/item/storage/vore_egg/VORE_EGG = locate(/obj/item/storage/vore_egg) in get_turf(test.pred)
	TEST_ASSERT_NOTNULL(VORE_EGG, "no vore_egg laid at the pred's feet")
	TEST_ASSERT_EQUAL(VORE_EGG.occupant, test.prey, "egg occupant")
	TEST_ASSERT_EQUAL(test.prey.loc, VORE_EGG, "prey should be inside the egg")
	TEST_ASSERT_EQUAL(VORE_EGG.name, "Test Egg", "custom egg name")
	TEST_ASSERT(!test.vore_component.has_prey(), "belly should be empty after laying")
	log_test("egg: gestation 20ds elapsed after 11 belly ticks, prey laid as '[VORE_EGG.name]'")

	test_screenshot("egg", test.get_flat_icon_for_all_directions(VORE_EGG))

	// Direct hatch: occupant pops back out onto the ground.
	VORE_EGG.hatch(test.pred)
	TEST_ASSERT_NULL(VORE_EGG.occupant, "occupant should be null after hatch")
	TEST_ASSERT_NOTEQUAL(test.prey.loc, VORE_EGG, "prey should be out of the egg")
	TEST_ASSERT_EQUAL(test.prey.loc, get_turf(test.pred), "prey dropped at the pred's feet")
	log_test("egg: hatched, prey released")
	test.teardown()

// Egg hatched via attackby (the in-hand cracking path) with its do_after.
/datum/unit_test/vore_egg_hatch
	parent_type = /datum/unit_test/vore_base

/datum/unit_test/vore_egg_hatch/Run()
	var/datum/unit_test/vore_base/test = src
	test.setup()
	test.insert_prey()

	test.belly.egg_gestation = 20
	test.mode(VORE_TEST_EGG)
	test.tick_belly(11)

	var/obj/item/storage/vore_egg/VORE_EGG = locate(/obj/item/storage/vore_egg) in get_turf(test.pred)
	TEST_ASSERT_NOTNULL(VORE_EGG, "no egg laid")

	var/obj/item/pen = allocate(/obj/item/pen)
	VORE_EGG.attackby(pen, test.pred)
	sleep(VORE_TEST_EGG_HATCH_TIME + 2 SECONDS)
	TEST_ASSERT_NULL(VORE_EGG.occupant, "egg should hatch after attackby do_after")
	TEST_ASSERT_NOTEQUAL(test.prey.loc, VORE_EGG, "prey should be free")
	log_test("egg attackby: cracked open with a pen, prey released")
	test.teardown()

// Struggle transitions: a prey that can't escape (escape_chance 0) rolls the
// belly's digest/absorb/transfer chances. Digest variant.
/datum/unit_test/vore_struggle_digest
	parent_type = /datum/unit_test/vore_base

/datum/unit_test/vore_struggle_digest/Run()
	var/datum/unit_test/vore_base/test = src
	test.setup()
	test.insert_prey()

	test.belly.escape_chance = 0
	test.belly.digest_chance = 100
	test.belly.absorb_chance = 0
	test.belly.transfer_chance = 0

	test.belly.container_resist_act(test.prey)
	TEST_ASSERT_EQUAL(test.belly.digest_mode, GLOB.digest_modes[VORE_TEST_DIGEST], "belly should shift into Digest")
	TEST_ASSERT_EQUAL(test.prey.loc, test.belly, "prey should stay inside")
	log_test("struggle: failed escape rolled digest_chance -> Digest mode")
	test.teardown()

// Struggle transitions: absorb variant.
/datum/unit_test/vore_struggle_absorb
	parent_type = /datum/unit_test/vore_base

/datum/unit_test/vore_struggle_absorb/Run()
	var/datum/unit_test/vore_base/test = src
	test.setup()
	test.insert_prey()

	test.belly.escape_chance = 0
	test.belly.digest_chance = 0
	test.belly.absorb_chance = 100
	test.belly.transfer_chance = 0

	test.belly.container_resist_act(test.prey)
	TEST_ASSERT_EQUAL(test.belly.digest_mode, GLOB.digest_modes[VORE_TEST_ABSORB], "belly should shift into Absorb")
	TEST_ASSERT(HAS_TRAIT_FROM(test.prey, TRAIT_RESTRAINED, VORE_TEST_SOURCE), "prey should be absorbed (restrained)")
	TEST_ASSERT(HAS_TRAIT_FROM(test.prey, TRAIT_STASIS, VORE_TEST_SOURCE), "prey should be in stasis")
	log_test("struggle: failed escape rolled absorb_chance -> Absorb mode + restraint/stasis traits")
	test.teardown()

// Struggle transitions: transfer variant + audible struggles (public).
/datum/unit_test/vore_struggle_transfer
	parent_type = /datum/unit_test/vore_base

/datum/unit_test/vore_struggle_transfer/Run()
	var/datum/unit_test/vore_base/test = src
	test.setup()

	// Second belly to transfer into.
	var/obj/vore_belly/belly2 = new /obj/vore_belly(test.pred, test.vore_component)
	TEST_ASSERT_EQUAL(length(test.vore_component.vore_bellies), 2, "second belly registered")

	test.insert_prey()
	test.belly.escape_chance = 0
	test.belly.transfer_chance = 100
	test.belly.digest_chance = 0
	test.belly.absorb_chance = 0
	test.belly.autotransfer_enabled = TRUE
	test.belly.autotransfer_target = belly2

	// Bystander two tiles away should hear the struggle.
	var/mob/living/carbon/human/dummy/consistent/vore_listener/listener = allocate(/mob/living/carbon/human/dummy/consistent/vore_listener)
	listener.forceMove(get_step(test.pred, NORTH))

	test.belly.container_resist_act(test.prey)
	TEST_ASSERT_EQUAL(test.prey.loc, belly2, "prey should be sloshed into the second belly")
	TEST_ASSERT_EQUAL(length(test.belly.contents), 0, "first belly empty")
	TEST_ASSERT(length(listener.heard_messages) > 0, "bystander should hear the struggle (public_struggle)")
	log_test("struggle: failed escape rolled transfer_chance -> prey moved to belly2; bystander heard [length(listener.heard_messages)] message(s)")
	test.teardown()

// Audible struggles, private variant: public_struggle off = bystanders hear
// nothing even standing right next to the pred.
/datum/unit_test/vore_struggle_private
	parent_type = /datum/unit_test/vore_base

/datum/unit_test/vore_struggle_private/Run()
	var/datum/unit_test/vore_base/test = src
	test.setup()
	test.insert_prey()

	test.belly.escape_chance = 0
	test.belly.digest_chance = 100
	test.belly.public_struggle = FALSE

	var/mob/living/carbon/human/dummy/consistent/vore_listener/listener = allocate(/mob/living/carbon/human/dummy/consistent/vore_listener)
	listener.forceMove(get_step(test.pred, NORTH))

	test.belly.container_resist_act(test.prey)
	TEST_ASSERT_EQUAL(length(listener.heard_messages), 0, "bystander should NOT hear the struggle (public_struggle off)")
	TEST_ASSERT_EQUAL(test.belly.digest_mode, GLOB.digest_modes[VORE_TEST_DIGEST], "transition still happened")
	log_test("struggle: public_struggle off - bystander heard nothing, mode transition unaffected")
	test.teardown()

// Auto-transfer (part 1 regression): prey slosh into the target belly on the
// autotransfer_delay timer, driven by live SSvore ticks.
/datum/unit_test/vore_autotransfer
	parent_type = /datum/unit_test/vore_base

/datum/unit_test/vore_autotransfer/Run()
	var/datum/unit_test/vore_base/test = src
	test.setup()

	var/obj/vore_belly/belly2 = new /obj/vore_belly(test.pred, test.vore_component)
	test.insert_prey()

	test.belly.autotransfer_enabled = TRUE
	test.belly.autotransfer_target = belly2
	test.belly.autotransfer_delay = 4 // 2 SSvore ticks at spt=2

	sleep(80) // 8s: worst case two 2s-wait SSvore ticks land inside this window
	TEST_ASSERT_EQUAL(test.prey.loc, belly2, "prey should auto-transfer after the delay")
	TEST_ASSERT_EQUAL(length(test.belly.contents), 0, "first belly empty after transfer")
	log_test("auto-transfer: prey slid into the target belly on the timer")
	test.teardown()

// Belly examine messages: default + custom message lists through the real
// carbon examine hook.
/datum/unit_test/vore_examine
	parent_type = /datum/unit_test/vore_base

/datum/unit_test/vore_examine/Run()
	var/datum/unit_test/vore_base/test = src
	test.setup()

	var/mob/living/carbon/human/dummy/consistent/observer = allocate(/mob/living/carbon/human/dummy/consistent)
	// The carbon examine hook derefs user.mind.can_see_exploitables; a bare
	// allocated dummy has no mind and would runtime. Same idiom the other
	// unit-test suites use (bake_a_cake, metabolizing).
	observer.mind = new /datum/mind(null)
	observer.forceMove(get_step(test.pred, NORTH))

	// Empty belly: the hook should add no bulge message at all.
	var/list/lines = test.pred.examine(observer)
	var/found_empty = FALSE
	for(var/line in lines)
		if(findtext(line, "Vore Prey"))
			found_empty = TRUE
	TEST_ASSERT(!found_empty, "no prey mention expected with an empty belly")

	// Belly with prey: one of the examine messages should name the prey.
	test.insert_prey()
	lines = test.pred.examine(observer)
	var/found = FALSE
	for(var/line in lines)
		if(findtext(line, "Vore Prey"))
			found = TRUE
			break
	TEST_ASSERT(found, "examine should show a bulging-belly message naming the prey")

	// Custom messages override the glob list.
	test.belly.examine_messages = list("%pred's belly is a test drum with %prey rattling inside.")
	lines = test.pred.examine(observer)
	found = FALSE
	for(var/line in lines)
		if(findtext(line, "test drum"))
			found = TRUE
			break
	TEST_ASSERT(found, "custom examine message should be used")
	log_test("examine: bulge message via carbon examine hook, custom messages override glob list")
	test.teardown()

// Drain (part 1 regression): nutrition moves prey -> pred without damage.
/datum/unit_test/vore_drain
	parent_type = /datum/unit_test/vore_base

/datum/unit_test/vore_drain/Run()
	var/datum/unit_test/vore_base/test = src
	test.setup()
	test.insert_prey()

	test.prey.nutrition = 600
	test.pred.nutrition = 300
	// dummy/consistent is innately godmode and can_adjust_brute_loss()
	// rejects godmode targets, so the damage below would silently no-op.
	REMOVE_TRAIT(test.prey, TRAIT_GODMODE, INNATE_TRAIT)
	test.prey.adjust_brute_loss(20) // drain must not heal or hurt
	test.mode(VORE_TEST_DRAIN)

	test.tick_belly(1)
	// NUTRITION_PER_DAMAGE(2) * 2 * spt(2) = 8 per tick
	TEST_ASSERT_EQUAL(test.prey.nutrition, 592, "prey should lose 8 nutrition")
	TEST_ASSERT_EQUAL(test.pred.nutrition, 308, "pred should gain 8 nutrition")
	TEST_ASSERT_EQUAL(test.prey.get_brute_loss(), 20, "drain deals no damage")
	log_test("drain: 8 nutrition moved prey->pred in one tick, no damage done")
	test.teardown()

// Heal (part 1 regression): brute/burn heal at the pred's nutrition cost.
/datum/unit_test/vore_heal
	parent_type = /datum/unit_test/vore_base

/datum/unit_test/vore_heal/Run()
	var/datum/unit_test/vore_base/test = src
	test.setup()
	test.insert_prey()

	test.prey.nutrition = 600
	test.pred.nutrition = 600
	// dummy/consistent is innately godmode: can_adjust_brute_loss() rejects
	// godmode targets, which would no-op both the damage below AND the
	// port's (unforced) heal procs. Drop the trait for the regression.
	REMOVE_TRAIT(test.prey, TRAIT_GODMODE, INNATE_TRAIT)
	test.prey.adjust_brute_loss(20)
	test.prey.adjust_fire_loss(10)
	test.mode(VORE_TEST_HEAL)

	test.tick_belly(1)
	// heal 0.5 * spt(2) = 1 brute + 1 burn; pred pays 2 nutrition per point healed
	TEST_ASSERT_EQUAL(test.prey.get_brute_loss(), 19, "1 brute healed")
	TEST_ASSERT_EQUAL(test.prey.get_fire_loss(), 9, "1 burn healed")
	TEST_ASSERT_EQUAL(test.pred.nutrition, 596, "pred paid 2 nutrition per healed point")
	log_test("heal: 1 brute + 1 burn healed per tick, pred nutrition paid accordingly")
	test.teardown()

// SPLURT MODULAR EDIT END