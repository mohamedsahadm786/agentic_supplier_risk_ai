// Turn any API error into a plain, human-readable string.
//
// FastAPI returns `detail` as a string for most errors, but for validation
// errors (HTTP 422) it returns a list of objects like
// { type, loc, msg, input, ctx }. Rendering that list directly in JSX makes
// React throw (error #31) and the whole page goes blank, so every place that
// shows an API error should go through this helper.
export function getErrorMessage(err, fallback = 'Something went wrong. Please try again.') {
  const detail = err?.response?.data?.detail;

  if (!detail) {
    if (err?.response?.status === 422) return 'Some of the information entered is not valid.';
    if (err?.message === 'Network Error') return 'Cannot reach the server. Please check your connection and try again.';
    return fallback;
  }

  if (typeof detail === 'string') return detail;

  if (Array.isArray(detail)) {
    const parts = detail.map((d) => {
      if (typeof d === 'string') return d;
      const field = Array.isArray(d?.loc)
        ? d.loc.filter((p) => p !== 'body' && p !== 'query').join(' ').replace(/_/g, ' ')
        : '';
      const msg = d?.msg || 'is invalid';
      return field ? `${field.charAt(0).toUpperCase()}${field.slice(1)}: ${msg}` : msg;
    });
    return parts.join(' · ') || fallback;
  }

  if (typeof detail === 'object') return detail.msg || detail.message || fallback;

  return String(detail);
}
