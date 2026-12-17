

###### (Automatically generated documentation)

# Add Sunspace System

## Description
Adds controlled cross-mixing between two zones and natural ventilation to the sunspace.

## Modeler Description
Starts harvesting near the scheduled heating setpoint and stops near the scheduled cooling setpoint; heat rejection is exclusive.

## Measure Type
EnergyPlusMeasure

## Taxonomy


## Arguments


### Sunspace zone name

**Name:** sunspace_zone_name,
**Type:** String,
**Units:** ,
**Required:** true,
**Model Dependent:** false


### Backspace zone name

**Name:** backspace_zone_name,
**Type:** String,
**Units:** ,
**Required:** true,
**Model Dependent:** false


### Cross-mixing flow

**Name:** xmix_design_flow_cfm,
**Type:** Double,
**Units:** cfm,
**Required:** true,
**Model Dependent:** false


### Cross-mixing opening temperature difference

**Name:** xmix_open_delta_c,
**Type:** Double,
**Units:** C,
**Required:** true,
**Model Dependent:** false


### Cross-mixing closing temperature difference

**Name:** xmix_close_delta_c,
**Type:** Double,
**Units:** C,
**Required:** true,
**Model Dependent:** false


### Allow harvest to start this far above the heating setpoint or below

**Name:** mix_heating_margin_c,
**Type:** Double,
**Units:** C,
**Required:** true,
**Model Dependent:** false


### Stop harvesting this far below the cooling setpoint

**Name:** mix_cooling_margin_c,
**Type:** Double,
**Units:** C,
**Required:** true,
**Model Dependent:** false


### Natural ventilation flow

**Name:** vent_design_flow_cfm,
**Type:** Double,
**Units:** cfm,
**Required:** true,
**Model Dependent:** false


### Minimum sunspace-to-outdoor difference for heat rejection

**Name:** vent_min_sun_out_delta_c,
**Type:** Double,
**Units:** C,
**Required:** true,
**Model Dependent:** false






