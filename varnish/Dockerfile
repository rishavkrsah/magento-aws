FROM varnish:7.5.0

# Copy our Magento VCL
COPY default.vcl /etc/varnish/default.vcl

# Varnish cache size: 64 MB (tiny instance)
ENV VARNISH_SIZE=64M

EXPOSE 6081 6082

CMD ["varnishd", \
     "-F", \
     "-f", "/etc/varnish/default.vcl", \
     "-s", "malloc,64M", \
     "-T", "0.0.0.0:6082", \
     "-a", "0.0.0.0:6081"]
