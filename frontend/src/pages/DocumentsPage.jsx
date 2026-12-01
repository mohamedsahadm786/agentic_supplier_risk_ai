import { useState, useEffect } from 'react';
import { useNavigate } from 'react-router-dom';
import { Search, FileText, ExternalLink } from 'lucide-react';
import AppLayout from '../components/layout/AppLayout';
import { suppliersAPI, documentsAPI } from '../services/api';
import { getErrorMessage } from '../utils/errors';

function formatSize(bytes) {
  if (!bytes) return '—';
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

function formatDate(d) {
  if (!d) return '—';
  try {
    return new Date(d).toLocaleDateString('en-GB', { day: '2-digit', month: 'short', year: 'numeric' });
  } catch { return '—'; }
}

function prettyType(t) {
  const s = (t || 'other').replace(/_/g, ' ');
  return s.charAt(0).toUpperCase() + s.slice(1);
}

export default function DocumentsPage() {
  const navigate = useNavigate();

  const [documents,  setDocuments]  = useState([]);
  const [loading,    setLoading]    = useState(true);
  const [error,      setError]      = useState(null);
  const [search,     setSearch]     = useState('');
  const [filterType, setFilterType] = useState('All');

  useEffect(() => {
    const fetchAll = async () => {
      setLoading(true);
      try {
        // The API lists documents per supplier, so load suppliers first
        const suppRes   = await suppliersAPI.getAll();
        const suppliers = Array.isArray(suppRes.data) ? suppRes.data : [];

        const results = await Promise.allSettled(
          suppliers.map(s => documentsAPI.getBySupplier(s.supplier_id))
        );

        const all = [];
        results.forEach((r, i) => {
          if (r.status !== 'fulfilled') return;
          const raw  = r.value.data;
          const docs = Array.isArray(raw) ? raw
            : Array.isArray(raw?.documents) ? raw.documents
            : Array.isArray(raw?.items) ? raw.items : [];
          docs.forEach(d => all.push({
            ...d,
            supplier_id:   suppliers[i].supplier_id,
            supplier_name: suppliers[i].supplier_name,
          }));
        });

        all.sort((a, b) => new Date(b.uploaded_at || 0) - new Date(a.uploaded_at || 0));
        setDocuments(all);

        if (results.some(r => r.status === 'rejected')) {
          setError('Some suppliers\' documents could not be loaded.');
        }
      } catch (err) {
        setError(getErrorMessage(err, 'Failed to load documents.'));
      } finally {
        setLoading(false);
      }
    };
    fetchAll();
  }, []);

  const types = ['All', ...Array.from(new Set(documents.map(d => d.document_type || 'other')))];

  const filtered = documents.filter(d => {
    const q = search.toLowerCase();
    const matchSearch = !q
      || (d.file_name || '').toLowerCase().includes(q)
      || (d.supplier_name || '').toLowerCase().includes(q);
    const matchType = filterType === 'All' || (d.document_type || 'other') === filterType;
    return matchSearch && matchType;
  });

  return (
    <AppLayout>

      {/* Header */}
      <div style={{ marginBottom: '28px' }}>
        <h1 style={{ fontFamily: 'Syne, sans-serif', fontSize: '1.5rem', fontWeight: 700, color: '#E2E8F0' }}>
          Documents
        </h1>
        <p style={{ fontFamily: 'DM Sans, sans-serif', fontSize: '0.875rem', color: '#64748B', marginTop: '4px' }}>
          {documents.length} uploaded document{documents.length !== 1 ? 's' : ''} across your suppliers
        </p>
      </div>

      {/* Filters */}
      <div className="glass-card" style={{
        padding: '16px 20px', marginBottom: '20px',
        display: 'flex', gap: '12px', flexWrap: 'wrap', alignItems: 'center',
      }}>
        <div style={{ position: 'relative', flex: '1', minWidth: '200px' }}>
          <Search size={16} style={{
            position: 'absolute', left: '12px', top: '50%', transform: 'translateY(-50%)', color: '#4A6080',
          }} />
          <input
            type="text"
            value={search}
            onChange={e => setSearch(e.target.value)}
            className="cyber-input"
            placeholder="Search by file or supplier name..."
            style={{ paddingLeft: '36px' }}
          />
        </div>
        <select
          value={filterType}
          onChange={e => setFilterType(e.target.value)}
          className="cyber-input"
          style={{ width: 'auto', minWidth: '180px', cursor: 'pointer' }}
        >
          {types.map(t => (
            <option key={t} value={t}>{t === 'All' ? 'All Document Types' : prettyType(t)}</option>
          ))}
        </select>
      </div>

      {/* Error */}
      {error && (
        <div style={{
          background: 'rgba(239,68,68,0.1)', border: '1px solid rgba(239,68,68,0.3)',
          borderRadius: '10px', padding: '14px 18px', marginBottom: '20px',
          color: '#EF4444', fontFamily: 'DM Sans, sans-serif', fontSize: '0.875rem',
        }}>
          ⚠️ {error}
        </div>
      )}

      {/* Table */}
      <div className="glass-card" style={{ overflow: 'hidden' }}>
        {loading ? (
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', height: '300px', color: '#4A6080', fontFamily: 'DM Sans, sans-serif', gap: '12px' }}>
            <div style={{ width: '20px', height: '20px', border: '2px solid rgba(0,212,255,0.2)', borderTop: '2px solid #00D4FF', borderRadius: '50%', animation: 'spin 1s linear infinite' }} />
            Loading documents...
          </div>
        ) : filtered.length === 0 ? (
          <div style={{ textAlign: 'center', padding: '60px', color: '#4A6080', fontFamily: 'DM Sans, sans-serif' }}>
            {documents.length === 0 ? (
              <>
                <p style={{ marginBottom: '16px' }}>
                  No documents yet. Open a supplier to upload its PDFs.
                </p>
                <button onClick={() => navigate('/suppliers')} className="btn-cyber" style={{ padding: '9px 20px' }}>
                  Go to Suppliers
                </button>
              </>
            ) : 'No documents match your filters.'}
          </div>
        ) : (
          <table className="cyber-table">
            <thead>
              <tr>
                <th>Document</th>
                <th>Type</th>
                <th>Supplier</th>
                <th>Size</th>
                <th>Uploaded</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              {filtered.map(d => (
                <tr
                  key={d.document_id}
                  style={{ cursor: 'pointer' }}
                  onClick={() => navigate(`/suppliers/${d.supplier_id}`)}
                  title="Open supplier"
                >
                  <td style={{ fontFamily: 'DM Sans, sans-serif', color: '#E2E8F0', fontWeight: 500 }}>
                    <span style={{ display: 'inline-flex', alignItems: 'center', gap: '8px' }}>
                      <FileText size={16} color="#00D4FF" />
                      {d.file_name || 'Document'}
                    </span>
                  </td>
                  <td style={{ fontFamily: 'DM Sans, sans-serif', fontSize: '0.85rem', color: '#94A3B8' }}>
                    {prettyType(d.document_type)}
                  </td>
                  <td style={{ fontFamily: 'DM Sans, sans-serif', fontSize: '0.85rem', color: '#94A3B8' }}>
                    {d.supplier_name || '—'}
                  </td>
                  <td style={{ fontFamily: 'DM Sans, sans-serif', fontSize: '0.85rem', color: '#94A3B8' }}>
                    {formatSize(d.file_size_bytes ?? d.file_size)}
                  </td>
                  <td style={{ fontFamily: 'DM Sans, sans-serif', fontSize: '0.85rem', color: '#94A3B8' }}>
                    {formatDate(d.uploaded_at)}
                  </td>
                  <td style={{ textAlign: 'right' }}>
                    <ExternalLink size={15} color="#4A6080" />
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>
    </AppLayout>
  );
}
