module spi_master (
    input  logic       clk_i,   // system clock
    input  logic       rst_i,   // active-LOW asynchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic [1:0] adr_i,   // register address
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    output logic       sck_o,   // SPI clock
    output logic       mosi_o,  // SPI data out (master out, slave in)
    input  logic       miso_i   // SPI data in (master in, slave out)
);

    typedef enum logic [1:0] {S_IDLE, S_XFER, S_DONE} state_t;

    // registers
    logic [7:0] spcr, sper;
    logic       spif, wcol;
    state_t     state;

    // FIFOs
    logic [7:0] wf_mem [4];
    logic [1:0] wf_wp, wf_rp;
    logic [2:0] wf_cnt;
    logic [7:0] rf_mem [4];
    logic [1:0] rf_wp, rf_rp;
    logic [2:0] rf_cnt;

    // engine
    logic [7:0]  sr;
    logic        mosi_r;
    logic        sck_r;
    logic [10:0] cnt;
    logic [3:0]  ecnt;
    logic [1:0]  tcnt;
    logic [10:0] half_m1;

    // decoded control
    logic spe, spie, cpol, cpha;
    logic [1:0] icnt;
    assign spie = spcr[7];
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign icnt = sper[7:6];

    logic wffull, wfempty, rffull, rfempty;
    assign wffull  = (wf_cnt == 3'd4);
    assign wfempty = (wf_cnt == 3'd0);
    assign rffull  = (rf_cnt == 3'd4);
    assign rfempty = (rf_cnt == 3'd0);

    logic [7:0] spsr;
    assign spsr = {spif, wcol, 2'b00, wffull, wfempty, rffull, rfempty};

    // bus decode
    logic acc, acc_new, wr, rd;
    assign acc     = cyc_i & stb_i;
    assign acc_new = acc & ~ack_o;
    assign wr      = acc_new & we_i;
    assign rd      = acc_new & ~we_i;

    logic spdr_wr, wf_push, wcol_set, rf_pop, wf_pop, rf_push, spif_set;
    assign spdr_wr  = wr & (adr_i == 2'd2) & spe;
    assign wf_push  = spdr_wr & ~wffull;
    assign wcol_set = spdr_wr & wffull;
    assign rf_pop   = rd & (adr_i == 2'd2) & ~rfempty & spe;
    assign wf_pop   = spe & (state == S_IDLE) & ~wfempty;
    assign rf_push  = spe & (state == S_DONE);
    assign spif_set = rf_push & (tcnt == icnt);

    // rate code -> half period minus one
    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'b0000: half_m1 = 11'd0;     // 2
            4'b0001: half_m1 = 11'd1;     // 4
            4'b0010: half_m1 = 11'd3;     // 8
            4'b0011: half_m1 = 11'd15;    // 32
            4'b0100: half_m1 = 11'd31;    // 64
            4'b0101: half_m1 = 11'd7;     // 16
            4'b0110: half_m1 = 11'd63;    // 128
            4'b0111: half_m1 = 11'd127;   // 256
            4'b1000: half_m1 = 11'd255;   // 512
            4'b1001: half_m1 = 11'd511;   // 1024
            4'b1010: half_m1 = 11'd1023;  // 2048
            4'b1011: half_m1 = 11'd2047;  // 4096
            default: half_m1 = 11'd2047;
        endcase
    end

    assign sck_o  = sck_r & spe;
    assign mosi_o = cpha ? mosi_r : sr[7];
    assign inta_o = spif & spie;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            spcr   <= 8'h10;
            sper   <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            state  <= S_IDLE;
            wf_wp  <= '0; wf_rp <= '0; wf_cnt <= '0;
            rf_wp  <= '0; rf_rp <= '0; rf_cnt <= '0;
            sr     <= 8'h00;
            mosi_r <= 1'b0;
            sck_r  <= 1'b0;
            cnt    <= '0;
            ecnt   <= '0;
            tcnt   <= '0;
            for (int i = 0; i < 4; i++) begin
                wf_mem[i] <= 8'h00;
                rf_mem[i] <= 8'h00;
            end
        end else begin
            ack_o <= acc_new;

            if (rd) begin
                case (adr_i)
                    2'd0: dat_o <= spcr;
                    2'd1: dat_o <= spsr;
                    2'd2: dat_o <= rf_mem[rf_rp];
                    2'd3: dat_o <= sper;
                endcase
            end

            if (wr && adr_i == 2'd0) spcr <= dat_i | 8'h10;
            if (wr && adr_i == 2'd3) sper <= dat_i;

            if (!spe) begin
                wf_wp <= '0; wf_rp <= '0; wf_cnt <= '0;
                rf_wp <= '0; rf_rp <= '0; rf_cnt <= '0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                tcnt  <= '0;
                state <= S_IDLE;
                sck_r <= 1'b0;
                cnt   <= '0;
                ecnt  <= '0;
            end else begin
                // write FIFO
                if (wf_push) begin
                    wf_mem[wf_wp] <= dat_i;
                    wf_wp <= wf_wp + 2'd1;
                end
                if (wf_pop) wf_rp <= wf_rp + 2'd1;
                wf_cnt <= wf_cnt + {2'b00, wf_push} - {2'b00, wf_pop};

                // read FIFO
                if (rf_push) begin
                    rf_mem[rf_wp] <= sr;
                    rf_wp <= rf_wp + 2'd1;
                end
                if (rf_pop) rf_rp <= rf_rp + 2'd1;
                rf_cnt <= rf_cnt + {2'b00, rf_push} - {2'b00, rf_pop};

                // flags
                if (wr && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (wcol_set) wcol <= 1'b1;
                if (spif_set) spif <= 1'b1;

                // engine
                case (state)
                    S_IDLE: begin
                        sck_r <= cpol;
                        if (!wfempty) begin
                            sr    <= wf_mem[wf_rp];
                            cnt   <= half_m1;
                            ecnt  <= '0;
                            state <= S_XFER;
                        end
                    end
                    S_XFER: begin
                        if (cnt == 11'd0) begin
                            sck_r <= ~sck_r;
                            cnt   <= half_m1;
                            ecnt  <= ecnt + 4'd1;
                            if (!ecnt[0]) begin
                                // leading edge
                                mosi_r <= sr[7];
                            end else begin
                                // trailing edge: sample and shift
                                sr <= {sr[6:0], miso_i};
                            end
                            if (ecnt == 4'd15) state <= S_DONE;
                        end else begin
                            cnt <= cnt - 11'd1;
                        end
                    end
                    S_DONE: begin
                        if (tcnt == icnt) tcnt <= '0;
                        else              tcnt <= tcnt + 2'd1;
                        state <= S_IDLE;
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
