# 1. Define a schema contract for room configuration
let RoomSpec = {
  room | String,
  delay_minutes | Number | default = 5,
}
in

# 2. Function that generates a presence-lighting automation for a room
let make_presence_rule = fun raw_spec =>
  let spec = raw_spec | RoomSpec in
  let sensor_id = "binary_sensor.%{spec.room}_combined_presence" in
  {
    alias = "%{spec.room}: Presence Lighting",
    id = "presence_light_%{spec.room}",
    mode = "restart",
    triggers = [
      {
        trigger = "state",
        entity_id = sensor_id,
        to = "on",
      },
    ],
    actions = [
      {
        action = "light.turn_on",
        target = { area_id = spec.room },
      },
      {
        wait_for_trigger = [
          {
            trigger = "state",
            entity_id = sensor_id,
            to = "off",
          },
        ],
      },
      {
        delay = { minutes = spec.delay_minutes },
      },
      {
        action = "light.turn_off",
        target = { area_id = spec.room },
      },
    ],
  }
in

# 3. Declare your rooms and generate the automation list
[
  make_presence_rule { room = "living_room", delay_minutes = 5 },
  make_presence_rule { room = "hallway", delay_minutes = 1 },
  make_presence_rule { room = "office" }, # Uses default delay_minutes = 5
]
