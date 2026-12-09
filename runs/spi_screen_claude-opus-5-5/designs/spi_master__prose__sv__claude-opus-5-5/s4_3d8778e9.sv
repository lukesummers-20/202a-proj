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

    logic [7:0] spcr, sper;
    logic       spif, wcol;
    state_t     state;

    logic       spie, spe, cpol, cpha;
    logic [1:0] spr, espr, icnt;
    assign spie = spcr[7];
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign spr  = spcr[1:0];
    assign espr = sper[1:0];
    assign icnt = sper[7:6];

    // FIFOs
    logic [7:0] wf_mem [0:3];
    logic [1:0] wf_wp, wf_rp;
    logic [2:0] wf_cnt;
    logic [7:0] rf_mem [0:3];
    logic [1:0] rf_wp, rf_rp;
    logic [2:0] rf_cnt;

    logic wf_full, wf_empty, rf_full, rf_empty;
    assign wf_full  = (wf_cnt == 3'd4);
    assign wf_empty = (wf_cnt == 3'd0);
    assign rf_full  = (rf_cnt == 3'd4);
    assign rf_empty = (rf_cnt == 3'd0);

    logic acc;
    logic wf_push, wf_pop, rf_push, rf_pop;
    assign acc     = cyc_i & stb_i & ~ack_o;
    assign wf_push = acc & we_i & (adr_i == 2'd2) & spe & ~wf_full;
    assign wf_pop  = (state == S_IDLE) & spe & ~wf_empty;
    assign rf_push = (state == S_DONE) & spe;
    assign rf_pop  = acc & ~we_i & (adr_i == 2'd2) & spe & ~rf_empty;

    // divider reload (half period - 1)
    logic [11:0] hlf;
    always_comb begin
        case ({espr, spr})
            4'd0:    hlf = 12'd0;
            4'd1:    hlf = 12'd1;
            4'd2:    hlf = 12'd3;
            4'd3:    hlf = 12'd15;
            4'd4:    hlf = 12'd31;
            4'd5:    hlf = 12'd7;
            4'd6:    hlf = 12'd63;
            4'd7:    hlf = 12'd127;
            4'd8:    hlf = 12'd255;
            4'd9:    hlf = 12'd511;
            4'd10:   hlf = 12'd1023;
            4'd11:   hlf = 12'd2047;
            default: hlf = 12'd2047;
        endcase
    end

    logic [11:0] cnt;
    logic [3:0]  ecnt;
    logic [7:0]  sr;
    logic        rx_bit;
    logic [1:0]  tcnt;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            spcr   <= 8'h10;
            sper   <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            inta_o <= 1'b0;
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
            state  <= S_IDLE;
            wf_wp  <= 2'd0; wf_rp <= 2'd0; wf_cnt <= 3'd0;
            rf_wp  <= 2'd0; rf_rp <= 2'd0; rf_cnt <= 3'd0;
            cnt    <= 12'd0;
            ecnt   <= 4'd0;
            sr     <= 8'h00;
            rx_bit <= 1'b0;
            tcnt   <= 2'd0;
            for (int i = 0; i < 4; i++) begin
                wf_mem[i] <= 8'h00;
                rf_mem[i] <= 8'h00;
            end
        end else begin
            // ---------------- bus ----------------
            ack_o <= acc;
            if (acc) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                        2'd3: sper <= dat_i;
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        2'd0: dat_o <= {spcr[7:5], 1'b1, spcr[3:0]};
                        2'd1: dat_o <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
                        2'd2: dat_o <= rf_mem[rf_rp];
                        default: dat_o <= sper;
                    endcase
                end
            end

            inta_o <= spif & spie;

            if (!spe) begin
                spif   <= 1'b0;
                wcol   <= 1'b0;
                sck_o  <= 1'b0;
                state  <= S_IDLE;
                wf_wp  <= 2'd0; wf_rp <= 2'd0; wf_cnt <= 3'd0;
                rf_wp  <= 2'd0; rf_rp <= 2'd0; rf_cnt <= 3'd0;
                tcnt   <= 2'd0;
                ecnt   <= 4'd0;
                cnt    <= 12'd0;
            end else begin
                // status flag writes
                if (acc && we_i && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (acc && we_i && adr_i == 2'd2 && wf_full)
                    wcol <= 1'b1;

                // write FIFO
                if (wf_push) begin
                    wf_mem[wf_wp] <= dat_i;
                    wf_wp <= wf_wp + 2'd1;
                end
                if (wf_pop) wf_rp <= wf_rp + 2'd1;
                if (wf_push && !wf_pop)      wf_cnt <= wf_cnt + 3'd1;
                else if (!wf_push && wf_pop) wf_cnt <= wf_cnt - 3'd1;

                // read FIFO
                if (rf_push) begin
                    rf_mem[rf_wp] <= sr;
                    rf_wp <= rf_wp + 2'd1;
                end
                if (rf_pop) rf_rp <= rf_rp + 2'd1;
                if (rf_push && !rf_pop)      rf_cnt <= rf_cnt + 3'd1;
                else if (!rf_push && rf_pop) rf_cnt <= rf_cnt - 3'd1;

                // transfer engine
                case (state)
                    S_IDLE: begin
                        sck_o <= cpol;
                        if (wf_pop) begin
                            sr    <= wf_mem[wf_rp];
                            if (!cpha) mosi_o <= wf_mem[wf_rp][7];
                            cnt   <= hlf;
                            ecnt  <= 4'd0;
                            state <= S_XFER;
                        end
                    end
                    S_XFER: begin
                        if (cnt == 12'd0) begin
                            cnt   <= hlf;
                            sck_o <= ~sck_o;
                            ecnt  <= ecnt + 4'd1;
                            if (sck_o == cpol) begin
                                // leading edge
                                if (!cpha) rx_bit <= miso_i;
                                else       mosi_o <= sr[7];
                            end else begin
                                // trailing edge
                                if (!cpha) begin
                                    sr     <= {sr[6:0], rx_bit};
                                    mosi_o <= sr[6];
                                end else begin
                                    sr <= {sr[6:0], miso_i};
                                end
                            end
                            if (ecnt == 4'd15) state <= S_DONE;
                        end else begin
                            cnt <= cnt - 12'd1;
                        end
                    end
                    S_DONE: begin
                        sck_o <= cpol;
                        state <= S_IDLE;
                        if (tcnt == icnt) begin
                            tcnt <= 2'd0;
                            spif <= 1'b1;
                        end else begin
                            tcnt <= tcnt + 2'd1;
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
