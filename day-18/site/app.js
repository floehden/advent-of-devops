// Display deployment information
document.addEventListener('DOMContentLoaded', () => {
    // Fetch deployment metadata
    fetch('/metadata.json')
        .then(response => response.json())
        .then(data => {
            document.getElementById('build-id').textContent = data.buildId || 'N/A';
            document.getElementById('deploy-time').textContent = new Date(data.deployedAt).toLocaleString();
            document.getElementById('version').textContent = data.version;
        })
        .catch(error => {
            console.error('Failed to load metadata:', error);
            document.getElementById('build-id').textContent = 'Unknown';
            document.getElementById('deploy-time').textContent = 'Unknown';
        });

    // Log to console
    console.log('🎄 Advent of DevOps - Day 18');
    console.log('Deployed with AWS S3 + CloudFront');
});
