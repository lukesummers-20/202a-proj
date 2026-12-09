import sys,shutil; sys.path.insert(0,'/private/tmp/claude-501/s/295853787553/scratchpad/rca2_rest/tools')
from patch import patch,S
for n in ['h_i2c_slave_table_s18','s_i2c_slave_prose_c0s3','s_i2c_slave_combined_c2s3','s_i2c_slave_prose_c1s2','s_i2c_slave_prose_c2s4','s_i2c_slave_prose_c3s4','s_i2c_slave_prose_c3s0','s_i2c_slave_prose_c1s3','s_i2c_slave_table_c0s3']:
    patch(n,[("7'h1E","7'h3C")])
for n in ['s_i2c_slave_prose_c1s2','h_i2c_slave_combined_s5','h_i2c_slave_prose_s3','h_i2c_slave_prose_s16','h_i2c_slave_wave_s1','h_i2c_slave_wave_s15','s_i2c_slave_wave_c3s3']:
    shutil.copy(f'{S}/orig/{n}.sv',f'{S}/patched/{n}_ORIG.sv')
