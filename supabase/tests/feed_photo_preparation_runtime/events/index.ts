interface RuntimeEvent {
  event_type: string;
  metadata?: { service_path?: string };
  event?: { reason?: string; cpu_time_used?: number; memory_used?: { total?: number } };
}

declare const EventManager: new () => AsyncIterable<RuntimeEvent>;

for await (const { event_type, metadata, event } of new EventManager()) {
  if (event_type !== "Shutdown" || !metadata?.service_path?.endsWith("/feed-photo-preparer")) {
    continue;
  }
  console.log(JSON.stringify({
    feed_photo_edge_usage: true,
    reason: event?.reason,
    cpu_ms: event?.cpu_time_used,
    memory_bytes_at_shutdown: event?.memory_used?.total,
  }));
}
