"""Integration contracts without Godot. Behavioural simulation: ai_rivals.gd.

These tests verify wiring, persistence and feature boundaries, not runtime AI.
"""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def function(source, name):
    return re.split(r"\n(?:static )?func ", source.split("func " + name + "(", 1)[1])[0]


class AiRivalsContracts(unittest.TestCase):
    def test_ten_stable_profiles_and_real_vehicles(self):
        profiles = read("scripts/ai/ai_rival_profile.gd")
        roster = function(profiles, "default_roster")
        ids = re.findall(r'_mk\(\s*"([^"]+)"', roster)
        self.assertEqual(len(ids), 10)
        self.assertEqual(len(set(ids)), 10)
        self.assertIn('"mitsubishi", "subaru", "golf"', profiles)
        for profile_id in ids:
            self.assertRegex(profile_id, r"^[a-z_]+$")

    def test_authoritative_clock_and_finish_not_missed_menu_signal(self):
        stage = read("scripts/rally_stage.gd")
        manager = read("scripts/ai/ai_race_manager.gd")
        ready = function(stage, "_ready")
        self.assertLess(ready.index("_maybe_start_ai_race()"), ready.index('game.call("finish_loading")'))
        process = function(stage, "_process")
        self.assertIn("ai_race.tick(delta, stage_time, timer_running)", process)
        self.assertLess(process.index("if is_paused:"), process.index("ai_race.tick("))
        self.assertLess(process.index("ai_race.tick("), process.index("_check_finish()"))
        self.assertIn("ai_race.finish_player(stage_time)", function(stage, "_finish_stage"))
        self.assertNotIn('connect("race_started"', manager)
        self.assertNotIn("Input.", manager)

    def test_disabled_and_free_roam_keep_original_mode(self):
        stage = read("scripts/rally_stage.gd")
        setup = function(stage, "_maybe_start_ai_race")
        for guard in ["get_ai_race_enabled", "track.free_roam", "count <= 0", "s_spawn().ai_rivals"]:
            self.assertIn(guard, setup)
        self.assertIn("network.point_at(distance)", setup)
        self.assertIn("network.total_length", setup)
        self.assertIn("clampi(ceili(length / 2.0) + 1, 8, 16000)", setup)

    def test_restart_does_not_recreate_models_and_keeps_experience(self):
        stage = read("scripts/rally_stage.gd")
        self.assertIn("ai_race.restart()", function(stage, "_apply_instant_restart"))
        restart = function(read("scripts/ai/ai_race_manager.gd"), "restart")
        self.assertIn("make_target(rival.profile)", restart)
        self.assertIn("rival.reset(", restart)
        self.assertNotIn("add_child(", restart)
        self.assertNotIn("reset_all(", restart)

    def test_settings_saved_by_setters_not_only_selection(self):
        game = read("scripts/game_state.gd")
        for name, key in [("set_ai_race_enabled", "enabled"), ("set_ai_rival_count", "count")]:
            body = function(game, name)
            self.assertIn(f'_conditions.set_value("ai", "{key}"', body)
            self.assertIn("save_conditions()", body)
        self.assertIn('get_value("ai", "enabled", true)', game)
        self.assertIn('get_value("ai", "count", 5)', game)
        menu = read("scripts/garage_track_panel.gd")
        self.assertIn('_ai_choice.item_selected.connect(_on_ai_selected)', menu)
        self.assertIn('game_node.call("set_ai_rival_count", count)', menu)
        scene = read("scenes/garage_track_panel.tscn")
        for node in ["AiTitle", "AiChoice", "AiHint"]:
            self.assertIn(f'name="{node}"', scene)

    def test_rivals_use_real_car_physics_without_rail_motion(self):
        rival = read("scripts/ai/ai_rival.gd")
        driver = read("scripts/ai/ai_vehicle_driver.gd")
        self.assertNotIn("ghost_car_rig", rival)
        self.assertIn("scene.instantiate() as RallyCar", driver)
        self.assertIn("car.external_control = true", driver)
        self.assertNotIn("cinematic_mode = true", driver)
        self.assertIn("car.input_provider = self", driver)
        update = function(rival, "update")
        self.assertNotIn("speed = move_toward", update)
        self.assertNotIn("s +=", update)
        self.assertNotIn("global_transform =", update)
        self.assertNotIn("lateral = clampf", update)
        self.assertIn("driver.target_point", update)
        observe = function(rival, "observe_motion")
        self.assertIn("driver.car.global_position", observe)
        self.assertIn("driver.car.linear_velocity", observe)
        self.assertNotIn("БЕЗ КОНТАКТА", read("scripts/ai/ai_race_manager.gd"))

    def test_external_control_is_not_cinematic_damage_exemption(self):
        car = read("scripts/rally_car.gd")
        self.assertIn("input_provider", function(car, "_physics_process"))
        self.assertIn("super._physics_process(delta)", function(car, "_physics_process"))
        self.assertNotIn("external_control", function(car, "_install_damage_visual"))
        self.assertIn("external_control", function(car, "_rumble"))
        self.assertIn("external_control", function(car, "_unhandled_input"))
        self.assertIn("external_control", function(car, "_exit_tree"))
        self.assertIn("_surface_owner()", function(car, "surface_contact"))
        self.assertIn("ancestor = ancestor.get_parent()", function(car, "_surface_owner"))

    def test_streamer_preserves_all_physical_cars_ground(self):
        streamer = read("scripts/world_streamer.gd")
        self.assertIn('race.call("physics_focuses")', function(streamer, "_request"))
        driver = read("scripts/ai/ai_vehicle_driver.gd")
        physics = function(driver, "_physics_process")
        self.assertIn('"is_area_ready"', physics)
        self.assertIn("car.freeze = true", physics)
        self.assertIn("Engine.get_physics_frames() + 2", physics)
        self.assertIn("_saved_velocity = car.linear_velocity", physics)
        self.assertIn("rescue_clear.call", physics)
        self.assertNotIn("apply_force", driver)
        self.assertNotIn("apply_central", driver)
        manager = read("scripts/ai/ai_race_manager.gd")
        tick = function(manager, "tick")
        self.assertLess(tick.index("rival.observe_motion(delta)"), tick.index('var traffic:'))

    def test_finish_is_measured_and_solid_finishers_clear_the_line(self):
        rival = read("scripts/ai/ai_rival.gd")
        update = function(rival, "update")
        self.assertIn("_previous_s", update)
        self.assertIn("advance > 0.0", update)
        self.assertIn("driver.has_finished = true", update)
        self.assertNotIn('other.get("finished"', function(rival, "_passing_lane"))
        driver = read("scripts/ai/ai_vehicle_driver.gd")
        physics = function(driver, "_physics_process")
        self.assertIn("if has_finished:", physics)
        self.assertIn("finish_forward", physics)
        self.assertIn("beyond", physics)

    def test_experience_is_local_shared_by_skill_and_bounded(self):
        memory = read("scripts/ai/ai_rival_memory.gd")
        self.assertIn('user://ai_rivals_save.cfg', memory)
        self.assertIn('"driver/" + profile_id', memory)
        self.assertIn('risk_seconds', memory)
        self.assertIn('0.025 - 1.5 * risk', memory)
        self.assertIn('clampf(old + change, 0.85, 1.10)', memory)
        self.assertNotIn("HTTP", memory)
        manager = read("scripts/ai/ai_race_manager.gd")
        finish = function(manager, "finish_player")
        self.assertIn("if _player_finished:", finish)
        self.assertIn("if not _training_saved:", finish)
        self.assertIn("memory.learn(", finish)
        self.assertIn("memory.save()", finish)
        self.assertNotIn("rubberband", manager)

    def test_braking_and_tactics_are_not_constant_speed_following(self):
        manager = read("scripts/ai/ai_race_manager.gd")
        target = function(manager, "make_target")
        self.assertIn("profile.brake_bias", target)
        self.assertIn("result[i + 1] * result[i + 1]", target)
        self.assertIn("memory.multiplier(profile.id, buckets[i])", target)
        rival = read("scripts/ai/ai_rival.gd")
        for token in ["_passing_lane(", "_recovery", "profile.aggression", "profile.fade", "profile.consistency"]:
            self.assertIn(token, rival)
        self.assertNotIn("profile.pace", function(rival, "update"))
        self.assertIn("project_player(local_pos, _player_s)", manager)
        self.assertIn("_project_segments", manager)
        headless = read("tests/ai_rivals.gd")
        for contract in ["_test_physical_executor", "_test_tactics", "_test_learning", "_test_projection_and_lifecycle"]:
            self.assertIn(contract, headless)

    def test_learning_has_independent_personality_attention(self):
        profile = read("scripts/ai/ai_rival_profile.gd")
        self.assertIn("imitation_weights", profile)
        attention = profile.split("var attention:", 1)[1].split("for i in range(out.size())", 1)[0]
        rows = re.findall(r"PackedFloat32Array\(\[([^]]+)\]\)", attention)
        self.assertEqual(len(rows), 10)
        self.assertEqual(len(set(rows)), 10)
        memory = read("scripts/ai/ai_rival_memory.gd")
        imitation = function(memory, "learn_player")
        for token in ['"braking"', '"throttle"', '"line"', '"headway"', "confidence",
                      "imitation_weights", "rng.randf_range", "profile.caution"]:
            self.assertIn(token, imitation)
        self.assertIn('"policy/" + profile_id', function(memory, "policy"))

    def test_player_evidence_is_quarantined_and_no_double_imitation(self):
        manager = read("scripts/ai/ai_race_manager.gd")
        collect = function(manager, "_collect_demonstration")
        self.assertIn("_demo_pending.clear()", collect)
        self.assertIn('"brake_input"', collect)
        self.assertIn('"throttle_input"', collect)
        self.assertIn('float(_demo_pending[0]["age"]) >= 1.0', collect)
        finish = function(manager, "finish_player")
        self.assertIn("memory.learn_player(rival.profile, demos, race_seed)", finish)
        # Old scalar imitation must not process the same demo a second time.
        self.assertIn("rival.finish_time, {}", finish)
        restart = function(manager, "restart")
        self.assertIn("_demo_pending.clear()", restart)

    def test_fresh_variation_can_be_replayed_and_is_not_speed_cheating(self):
        manager = read("scripts/ai/ai_race_manager.gd")
        restart = function(manager, "restart")
        self.assertIn("seed_override", restart)
        self.assertIn("_race_rng.randomize()", restart)
        self.assertIn("rival.reset(grid_s, offset, race_seed)", restart)
        rival = read("scripts/ai/ai_rival.gd")
        update = function(rival, "update")
        self.assertIn("_decision_clock -= delta", update)
        self.assertIn('learned.get("headway"', update)
        self.assertIn('learned.get("line"', update)
        self.assertIn('learned.get("throttle"', update)
        target = function(manager, "make_target")
        self.assertIn('policy["braking"]', target)
        self.assertNotIn("randf", target)

    def test_passing_predicts_future_occupancy(self):
        rival = read("scripts/ai/ai_rival.gd")
        planning = function(rival, "_passing_lane")
        self.assertIn("horizon", planning)
        self.assertIn('other.get("lateral_speed"', planning)
        self.assertIn('other.get("speed"', planning)
        self.assertIn("predicted_lateral", planning)
        headless = read("tests/ai_rivals.gd")
        self.assertIn("_test_selective_imitation", headless)
        self.assertIn("_test_race_variation", headless)
        self.assertIn("_test_observation_quarantine", headless)

    def test_opponent_model_is_independent_and_observation_only(self):
        rival = read("scripts/ai/ai_rival.gd")
        self.assertIn("var tactics := PlayerTactics.new()", rival)
        tactics = read("scripts/ai/ai_player_tactics.gd")
        tick = function(tactics, "tick")
        self.assertIn("PERCEPTION_M", tick)
        self.assertIn('player.get("valid", false)', tick)
        self.assertIn("_previous_s", tick)
        self.assertIn("_observe(", tick)
        self.assertIn("_resolve_attempt(", tick)
        self.assertNotIn("Input.", tactics)
        self.assertNotIn("brake_input", tactics)
        self.assertNotIn("throttle_input", tactics)
        self.assertNotIn("/root/RallyGame", tactics)
        observe = function(tactics, "_observe")
        for field in ['"line"', '"drift"', '"pace"', '"slowing"']:
            self.assertIn(field, observe)
        snapshot = function(read("scripts/ai/ai_race_manager.gd"), "_tactical_player_snapshot")
        for phase in ['"entry"', '"exit"', '"steady"']:
            self.assertIn(phase, snapshot)

    def test_outcomes_not_proposals_train_the_tactical_policy(self):
        tactics = read("scripts/ai/ai_player_tactics.gd")
        propose = function(tactics, "_choose_plan")
        self.assertIn('rec[action + "_wins"]', propose)
        self.assertIn('rec[action + "_losses"]', propose)
        self.assertIn("_profile.caution", propose)
        self.assertIn("_profile.aggression", propose)
        resolve = function(tactics, "_resolve_attempt")
        self.assertIn('"ahead_seconds"', resolve)
        self.assertIn('float(_pending["lane_sign"])', resolve)
        self.assertIn("_feedback(true)", resolve)
        self.assertIn("_feedback(false)", resolve)
        self.assertNotIn("_feedback", function(tactics, "lose_sight"))
        self.assertNotIn("_feedback", function(tactics, "cancel_attempt"))
        self.assertNotIn("_feedback", function(tactics, "proposal"))

    def test_tactical_proposals_cannot_skip_occupancy_or_add_speed(self):
        update = function(read("scripts/ai/ai_rival.gd"), "update")
        plan = update.split("var candidate :=", 1)[1].split("# Failure is measured", 1)[0]
        self.assertIn("_passing_lane(", plan)
        self.assertIn("is_equal_approx(safe_lane, candidate)", plan)
        self.assertLess(plan.index("is_equal_approx"), plan.index("tactics.accept(plan)"))
        self.assertNotIn("desired =", plan)
        self.assertNotIn("speed =", plan)
        self.assertIn("tactics.cancel_attempt()", plan)
        self.assertIn("limit >= 2.2", update)

    def test_tactical_experience_is_committed_at_finish_not_during_ticks(self):
        manager = read("scripts/ai/ai_race_manager.gd")
        finish = function(manager, "finish_player")
        self.assertIn("memory.save_tactics(rival.profile.id, rival.tactics.records)", finish)
        self.assertIn("if learn_from_player:", finish)
        self.assertIn("tactics_learned.emit", finish)
        self.assertIn("_experience_saved = memory.save() == OK", finish)
        self.assertNotIn("save_tactics", function(manager, "tick"))
        restart = function(manager, "restart")
        self.assertIn("memory.tactical_record(rival.profile.id)", restart)
        self.assertIn("last_tactical_report.clear()", restart)
        memory = read("scripts/ai/ai_rival_memory.gd")
        self.assertIn('"tactics/" + profile_id', function(memory, "tactical_record"))
        self.assertIn("is_finite", function(memory, "_clean_tactical_record"))
        self.assertIn("MAX_CONTEXTS", function(memory, "save_tactics"))
        self.assertIn('const VERSION := 2', memory)
        hud = function(manager, "_update_hud")
        self.assertIn("rival.tactics.observations", hud)
        self.assertIn("rival.tactics.attempts", hud)
        self.assertIn("rival.tactics.successes", hud)


if __name__ == "__main__":
    unittest.main()
