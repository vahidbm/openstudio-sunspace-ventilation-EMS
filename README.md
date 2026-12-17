# OpenStudio EMS Measure: Dynamic Sunspace Control

An **EnergyPlus Measure** for OpenStudio that automates temperature-driven cross-mixing and outdoor purge ventilation for attached sunspaces (solar greenhouses) using the Energy Management System (EMS).

---

## 📌 Why Use This Measure?

In passive solar modeling, relying on fixed schedules for zone-to-zone airflow often leads to:
- Overheating conditioned rooms during cold, sunny midday hours.
- Triggering mechanical cooling unnecessarily while it is cold outside.
- Underutilizing stored thermal energy.

This Measure injects dynamic **EnergyPlus EMS logic** into your model to replace fixed schedules with real-time temperature thresholds and built-in hysteresis.

