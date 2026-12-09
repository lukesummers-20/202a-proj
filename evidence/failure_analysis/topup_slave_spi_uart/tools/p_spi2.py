import sys; sys.path.insert(0,'/private/tmp/claude-501/s/295853787553/scratchpad/rca2_rest/tools')
from patch import patch
patch('h_spi_master_combined_s3',[('logic [1:0] icnt, rate;','logic [1:0] icnt; logic [3:0] rate;')])
patch('h_spi_master_wave_s19',[('{sper[7:6], spcr[1:0]}','{sper[1:0], spcr[1:0]}'),('bcnt == sper[1:0]','bcnt == sper[7:6]')])
patch('h_spi_master_wave_s6',[("{icnt_q, 4'b0000, espr_q}","{icnt_q, rsv_e_q, espr_q}"),('icnt_q <= dat_i[7:6];','icnt_q <= dat_i[7:6]; rsv_e_q <= dat_i[5:2];'),("icnt_q  <= 2'd0;","icnt_q  <= 2'd0; rsv_e_q <= 4'd0;"),('logic [1:0] spr_q, espr_q, icnt_q;','logic [1:0] spr_q, espr_q, icnt_q; logic [3:0] rsv_e_q;')])
patch('h_spi_master_wave_s13',[('sck_r_dummy_reset();',"sck_r <= 1'b0;"),('    state_t st;','    state_t st; logic sck_r;')])
patch('h_spi_master_table_s3',[('sh_tx  <= wmem[wf_rp];','sh_tx  <= cpha ? wmem[wf_rp] : (wmem[wf_rp] << 1);')])
patch('h_spi_master_prose_s17',[('if (!pend_v && !wempty)','if (!pend_v && !wempty && state == S_IDLE)')])
