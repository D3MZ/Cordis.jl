import assert from 'node:assert/strict';
import { medianInterval, compareTimings } from './statistics.mjs';

function sample(count, value) {
  const raw_ns = Array.from({ length: count }, (_, index) => value(index));
  const sorted = [...raw_ns].sort((left, right) => left - right);
  const middle = Math.floor(count / 2);
  return { raw_ns, target_samples: count, samples: count, median_ns: count % 2 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2 };
}

function checks(assert) {
  assert(medianInterval(Array.from({ length: 100 }, (_, index) => index + 1), 0.05).rank === 40, 'Known rank n=100');
  assert(medianInterval([1,2,3,4,5],0.05) === null, 'Insufficient samples');
  const native = sample(30, index => index + 10);
  const upstream = sample(30, index => 10 * (index + 10));
  assert(compareTimings(native,upstream,180).direction === 'faster','Faster');
  assert(compareTimings(upstream,native,180).direction === 'slower','Slower');
  assert(compareTimings(native,sample(30,index=>index+11),180).direction === 'inconclusive','Overlap');
  assert(compareTimings(native,native,180).direction === 'inconclusive','Equal');
  assert(compareTimings({...native,target_samples:31},upstream,180).direction === 'unverified','Truncated');
  assert(compareTimings({...native,median_ns:100},upstream,180).direction === 'unverified','Incorrect median');
  assert(compareTimings({...native,raw_ns:undefined},upstream,180).direction === 'unverified','Missing samples');
  assert(medianInterval(sample(1000,index=>index+10).raw_ns,0.05/360).rank > 400,'Large sample');
}

checks(assert);
console.log('Statistical comparison checks passed');
