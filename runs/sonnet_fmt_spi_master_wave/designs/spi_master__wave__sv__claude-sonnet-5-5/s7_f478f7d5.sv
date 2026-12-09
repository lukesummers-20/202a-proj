module spi_fifo4 (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       clr,
    input  logic       push,
    input  logic [7:0] din,
    input  logic       pop,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] wp, rp;
    logic [2:0] cnt;
    logic       do_push, do_pop;

    assign full    = (cnt == 3'd4);
    assign empty   = (cnt == 3'd0);
    assign do_push = push & ~full;
    assign do_pop  = pop & ~empty;
    assign dout    = mem[rp];

    always_ff @(posedge clk) begin
        if (do_push) mem[wp] <= din;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else if (clr) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else begin
            if (do_push) wp <= wp + 2'd1;
            if (do_pop)  rp <= rp + 2'd1;
            cnt <= cnt + {2'b00, do_push} - {2'b00, do_pop};
        end
    end
endmodule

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

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_DONE} state_t;
    state_t state;

    logic [7:0]  spcr, sper;
    logic        spif, wcol;
    logic        spe, cpol, cpha, spie;
    logic [1:0]  icnt;
    logic [3:0]  rate;
    logic [10:0] limit;
    logic [10:0] cnt;
    logic [3:0]  ecnt;
    logic        sck_int, mosi_r;
    logic [7:0]  tx, rx;
    logic [1:0]  tcnt;

    logic        access;
    logic [7:0]  rdata;

    logic        wf_push, wf_pop, wf_full, wf_empty;
    logic [7:0]  wf_dout;
    logic        rf_push, rf_pop, rf_full, rf_empty;
    logic [7:0]  rf_dout;

    assign spe  = spcr[6];
    assign spie = spcr[7];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign icnt = sper[7:6];
    assign rate = {sper[1:0], spcr[1:0]};

    always_comb begin
        case (rate)
            4'b0000: limit = 11'd0;
            4'b0001: limit = 11'd1;
            4'b0010: limit = 11'd3;
            4'b0011: limit = 11'd15;
            4'b0100: limit = 11'd31;
            4'b0101: limit = 11'd7;
            4'b0110: limit = 11'd63;
            4'b0111: limit = 11'd127;
            4'b1000: limit = 11'd255;
            4'b1001: limit = 11'd511;
            4'b1010: limit = 11'd1023;
            default: limit = 11'd2047;
        endcase
    end

    assign access = cyc_i & stb_i & ~ack_o;

    always_comb begin
        case (adr_i)
            2'd0:    rdata = {spcr[7:5], 1'b1, spcr[3:0]};
            2'd1:    rdata = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
            2'd2:    rdata = rf_dout;
            default: rdata = sper;
        endcase
    end

    assign wf_push = access & we_i & (adr_i == 2'd2) & spe;
    assign rf_pop  = access & ~we_i & (adr_i == 2'd2);
    assign wf_pop  = (state == S_IDLE) & spe & ~wf_empty;
    assign rf_push = (state == S_DONE) & spe;

    spi_fifo4 u_wf (
        .clk(clk_i), .rst_n(rst_i), .clr(~spe),
        .push(wf_push), .din(dat_i), .pop(wf_pop), .dout(wf_dout),
        .full(wf_full), .empty(wf_empty)
    );

    spi_fifo4 u_rf (
        .clk(clk_i), .rst_n(rst_i), .clr(~spe),
        .push(rf_push), .din(rx), .pop(rf_pop), .dout(rf_dout),
        .full(rf_full), .empty(rf_empty)
    );

    assign inta_o = spif & spie;
    assign sck_o  = spe & ((state == S_IDLE) ? cpol : sck_int);
    assign mosi_o = mosi_r;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
            spcr    <= 8'h10;
            sper    <= 8'h00;
            spif    <= 1'b0;
            wcol    <= 1'b0;
            state   <= S_IDLE;
            cnt     <= 11'd0;
            ecnt    <= 4'd0;
            sck_int <= 1'b0;
            mosi_r  <= 1'b0;
            tx      <= 8'h00;
            rx      <= 8'h00;
            tcnt    <= 2'd0;
        end else begin
            ack_o <= access;

            if (access) begin
                dat_o <= rdata;
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr <= dat_i;
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        2'd2: begin
                            if (spe & wf_full) wcol <= 1'b1;
                        end
                        default: sper <= dat_i;
                    endcase
                end
            end

            if (!spe) begin
                state <= S_IDLE;
                tcnt  <= 2'd0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                cnt   <= 11'd0;
                ecnt  <= 4'd0;
            end else begin
                case (state)
                    S_IDLE: begin
                        if (!wf_empty) begin
                            sck_int <= cpol;
                            cnt     <= 11'd0;
                            ecnt    <= 4'd0;
                            if (!cpha) begin
                                mosi_r <= wf_dout[7];
                                tx     <= {wf_dout[6:0], 1'b0};
                            end else begin
                                tx     <= wf_dout;
                            end
                            state <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (cnt == limit) begin
                            cnt     <= 11'd0;
                            sck_int <= ~sck_int;
                            ecnt    <= ecnt + 4'd1;
                            if (!cpha) begin
                                if (!ecnt[0]) rx <= {rx[6:0], miso_i};
                                else begin
                                    mosi_r <= tx[7];
                                    tx     <= {tx[6:0], 1'b0};
                                end
                            end else begin
                                if (!ecnt[0]) begin
                                    mosi_r <= tx[7];
                                    tx     <= {tx[6:0], 1'b0};
                                end else begin
                                    rx <= {rx[6:0], miso_i};
                                end
                            end
                            if (ecnt == 4'd15) state <= S_DONE;
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                    default: begin // S_DONE
                        state <= S_IDLE;
                        if (tcnt == icnt) begin
                            tcnt <= 2'd0;
                            spif <= 1'b1;
                        end else begin
                            tcnt <= tcnt + 2'd1;
                        end
                    end
                endcase
            end
        end
    end

endmodule
