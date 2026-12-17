# frozen_string_literal: true
require 'openstudio'
require 'digest'

class AddSunspaceSystem < OpenStudio::Measure::EnergyPlusMeasure
  CFM_TO_M3_S = 0.00047194745
  NUMBERS = {
    'xmix_design_flow_cfm' => [318.0, 'cfm', 'Cross-mixing flow'],
    'xmix_open_delta_c' => [3.0, 'C', 'Cross-mixing opening temperature difference'],
    'xmix_close_delta_c' => [1.0, 'C', 'Cross-mixing closing temperature difference'],
    'mix_heating_margin_c' => [1.0, 'C', 'Allow harvest to start this far above the heating setpoint or below'],
    'mix_cooling_margin_c' => [0.5, 'C', 'Stop harvesting this far below the cooling setpoint'],
    'vent_design_flow_cfm' => [212.0, 'cfm', 'Natural ventilation flow'],
    'vent_min_sun_out_delta_c' => [1.0, 'C', 'Minimum sunspace-to-outdoor difference for heat rejection']
  }.freeze

  def name
    'Add Sunspace System'
  end

  def description
    'Adds controlled cross-mixing between two zones and natural ventilation to the sunspace.'
  end

  def modeler_description
    'Starts harvesting near the scheduled heating setpoint and stops near the scheduled cooling setpoint; heat rejection is exclusive.'
  end

  def arguments(_workspace)
    args = OpenStudio::Measure::OSArgumentVector.new
    { 'sunspace_zone_name' => 'Sunspace 1', 'backspace_zone_name' => 'Room 1' }.each do |key, value|
      a = OpenStudio::Measure::OSArgument.makeStringArgument(key, true)
      a.setDisplayName(key.tr('_', ' ').capitalize)
      a.setDefaultValue(value)
      args << a
    end
    NUMBERS.each do |key, (value, units, label)|
      a = OpenStudio::Measure::OSArgument.makeDoubleArgument(key, true)
      a.setDisplayName(label)
      a.setUnits(units)
      a.setDefaultValue(value)
      args << a
    end
    args
  end

  def run(workspace, runner, user_arguments)
    super(workspace, runner, user_arguments)
    return false unless runner.validateUserArguments(arguments(workspace), user_arguments)

    zone_names = workspace.getObjectsByType('Zone'.to_IddObjectType).map(&:nameString)
    sun, room = %w[sunspace_zone_name backspace_zone_name].map do |key|
      requested = runner.getStringArgumentValue(key, user_arguments).strip
      zone_names.find { |n| n.casecmp(requested) == 0 } || (raise ArgumentError, "Zone not found: #{requested}")
    end
    raise ArgumentError, 'Select two distinct zones.' if sun == room

    p = NUMBERS.keys.to_h { |key| [key, runner.getDoubleArgumentValue(key, user_arguments)] }
    raise ArgumentError, 'Inputs must be finite.' unless p.values.all?(&:finite?)
    mx, vn = p.values_at('xmix_design_flow_cfm', 'vent_design_flow_cfm')
    xo, xc = p.values_at('xmix_open_delta_c', 'xmix_close_delta_c')
    start_margin = p.fetch('mix_heating_margin_c')
    raise ArgumentError, 'Heating margin must be nonnegative.' unless start_margin >= 0
    margin, purge_dt = p.values_at('mix_cooling_margin_c', 'vent_min_sun_out_delta_c')
    raise ArgumentError, 'Both flows must be positive.' unless mx > 0 && vn > 0
    raise ArgumentError, 'Require mix open > close >= 0.' unless xo > xc && xc >= 0
    raise ArgumentError, 'Cooling margin and purge delta must be positive.' unless margin > 0 && purge_dt > 0

    # Follow the room thermostat reference rather than duplicating its schedule.
    controls = workspace.getObjectsByType('ZoneControl:Thermostat'.to_IddObjectType).select do |therm|
      ref = therm.getTarget(1)
      next false unless ref.is_initialized
      target = ref.get
      if target.iddObject.type == 'ZoneList'.to_IddObjectType
        target.extensibleGroups.any? do |row|
          member = row.getString(0)
          member.is_initialized && member.get.casecmp(room) == 0
        end
      else
        target.nameString.casecmp(room) == 0
      end
    end
    raise ArgumentError, "Expected one ZoneControl:Thermostat for #{room}." unless controls.size == 1
    therm = controls.first
    pairs = (3...therm.numFields).step(2).select do |i|
      kind = therm.getString(i)
      kind.is_initialized && kind.get.casecmp('ThermostatSetpoint:DualSetpoint') == 0
    end
    raise ArgumentError, "Expected a dual-setpoint thermostat for #{room}." unless pairs.size == 1
    dual = therm.getTarget(pairs.first + 1)
    raise ArgumentError, 'Dual-setpoint object not resolved.' unless dual.is_initialized
    heat_schedule = dual.get.getTarget(1)
    raise ArgumentError, 'Heating schedule not resolved.' unless heat_schedule.is_initialized
    schedule = dual.get.getTarget(2)
    raise ArgumentError, 'Cooling schedule not resolved.' unless schedule.is_initialized
    cooling_schedule_name = schedule.get.nameString

    tag = 'SUNSPACE_' + Digest::SHA256.hexdigest([sun.downcase, room.downcase].join("\0"))[0, 16]
    n = ->(suffix) { "#{tag}_#{suffix}" }
    sch, mix, vent, ts, tr, to, ms, vs, ma, va, init, ctrl =
      %w[ON XMIX VENT T_SUN T_ROOM T_OUT STATE VENT_STATE XMIX_FLOW VENT_FLOW INIT CTRL].map(&n)
    ems = 'EnergyManagementSystem:'
    objects = OpenStudio::IdfObjectVector.new
    owned = []
    # Build and validate all field assignments before touching the workspace.
    add = lambda do |type, fields, rows = []|
      obj = OpenStudio::IdfObject.new(type.to_IddObjectType)
      fields.each do |i, v|
        ok = v.is_a?(Numeric) ? obj.setDouble(i, v.to_f) : obj.setString(i, v)
        raise "#{type} field #{i} rejected #{v.inspect}" unless ok
      end
      unless rows.empty?
        obj.clearExtensibleGroups
        rows.each do |value|
          count_before = obj.numExtensibleGroups
          obj.pushExtensibleGroup([value])
          unless obj.numExtensibleGroups == count_before + 1
            raise "#{type}: failed to append #{value}"
          end
        end
      end
      objects << obj
      owned << [type, fields.fetch(0) { rows.fetch(0) }]
    end

    add.call('Schedule:Constant', { 0 => sch, 2 => 1.0 })
    # Flow/Zone, zero uncontrolled flow; the EMS actuators write absolute m3/s.
    add.call('ZoneCrossMixing', { 0 => mix, 1 => room, 2 => sch, 3 => 'Flow/Zone',
                                 4 => 0, 8 => sun, 9 => 0 })
    # Leave temperature schedules blank. Wide scalar limits; no fan or wind terms.
    add.call('ZoneVentilation:DesignFlowRate', { 0 => vent, 1 => sun, 2 => sch,
             3 => 'Flow/Zone', 4 => 0, 8 => 'Natural', 9 => 0, 10 => 1, 11 => 1,
             12 => 0, 13 => 0, 14 => 0, 15 => -100, 17 => 100, 19 => -100,
             21 => -100, 23 => 100, 25 => 40 })

    [[ts, sun, 'Zone Mean Air Temperature'], [tr, room, 'Zone Mean Air Temperature'],
     [n.call('HEAT_SP'), heat_schedule.get.nameString, 'Schedule Value'],
     [n.call('COOL_SP'), cooling_schedule_name, 'Schedule Value'],
     [to, 'Environment', 'Site Outdoor Air Drybulb Temperature']].each do |sensor, key, var|
      add.call(ems + 'Sensor', { 0 => sensor, 1 => key, 2 => var })
    end
    [ms, vs].each { |state| add.call(ems + 'GlobalVariable', {}, [state]) }
    [[ma, mix, 'ZoneCrossMixing'], [va, vent, 'Zone Ventilation']].each do |act, key, type|
      add.call(ems + 'Actuator', { 0 => act, 1 => key, 2 => type, 3 => 'Air Exchange Flow Rate' })
    end
    add.call(ems + 'Program', { 0 => init }, [ms, vs, ma, va].map { |v| "SET #{v} = 0" })
    # Local variables keep Erl lines short. At equality, delta thresholds retain state.
    lines = [
      "SET MixDelta = #{ts} - #{tr}",
      "SET HarvestStart = #{n.call('HEAT_SP')} + #{start_margin}",
      "SET HarvestLimit = #{n.call('COOL_SP')} - #{margin}",
      "SET CoolDelta = #{ts} - #{to}",
      'IF HarvestStart >= HarvestLimit', "SET #{ms} = 0",
      "ELSEIF (#{to} >= #{n.call('COOL_SP')}) || (#{tr} >= HarvestLimit)",
      "SET #{ms} = 0",
      "ELSEIF (#{tr} <= HarvestStart) && (MixDelta > #{xo})", "SET #{ms} = 1",
      "ELSEIF MixDelta < #{xc}", "SET #{ms} = 0", 'ENDIF',
      "SET #{vs} = 0",
      "IF (#{ms} == 0) && (#{tr} >= #{n.call('COOL_SP')})",
      "IF (CoolDelta >= #{purge_dt}) && (MixDelta > 0)",
      "SET #{vs} = 1", 'ENDIF', 'ENDIF',
      "SET #{ma} = #{ms} * #{mx * CFM_TO_M3_S}",
      "SET #{va} = #{vs} * #{vn * CFM_TO_M3_S}"
    ]
    add.call(ems + 'Program', { 0 => ctrl }, lines)
    add.call(ems + 'ProgramCallingManager', { 0 => n.call('INIT_CM'), 1 => 'BeginNewEnvironment' }, [init])
    add.call(ems + 'ProgramCallingManager', { 0 => n.call('CTRL_CM'), 1 => 'BeginTimestepBeforePredictor' }, [ctrl])

    owned.reverse_each do |type, key|
      workspace.getObjectsByType(type.to_IddObjectType).each do |obj|
        first = obj.getString(0)
        obj.remove if first.is_initialized && first.get.casecmp(key) == 0
      end
    end
    added = workspace.addObjects(objects)
    raise "Added #{added.size} of #{objects.size} objects." unless added.size == objects.size
    runner.registerFinalCondition("#{tag}: #{sun} <-> #{room}, #{mx} cfm; sunspace natural ventilation #{vn} cfm. Cooling reference: #{cooling_schedule_name}; harvest margin #{margin} C; purge delta #{purge_dt} C.")
    true
  rescue StandardError => e
    runner.registerError("Sunspace measure failed: #{e.message}")
    false
  end
end

AddSunspaceSystem.new.registerWithApplication
