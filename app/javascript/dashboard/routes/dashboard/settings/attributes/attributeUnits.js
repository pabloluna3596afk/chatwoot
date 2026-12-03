export const MEASURE_UNITS = {
  quantity: [],
  weight: ['kg', 'g', 'lb', 'oz', 't'],
  distance: ['m', 'km', 'cm', 'mm', 'mi', 'ft'],
  duration: ['min', 'h', 's', 'day'],
  volume: ['L', 'mL', 'm³'],
  other: [],
};

export const measureForUnit = unit => {
  if (!unit) return 'quantity';
  return (
    Object.keys(MEASURE_UNITS).find(key => MEASURE_UNITS[key].includes(unit)) ||
    'other'
  );
};
