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

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_FIN} state_t;
    state_t state;

    logic [7:0] spcr, sper;
    logic       spif, wcol;

    logic       spe, spie, cpol, cpha;
    logic [3:0] rate;
    logic [1:0] icnt;

    assign spe  = spcr[6];
    assign spie = spcr[7];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign rate = {sper[1:0], spcr[1:0]};
    assign icnt = sper[7:6];

    // FIFOs
    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;

    logic wf_empty, wf_full, rf_empty, rf_full;
    assign wf_empty = (wcnt == 3'd0);
    assign wf_full  = (wcnt == 3'd4);
    assign rf_empty = (rcnt == 3'd0);
    assign rf_full  = (rcnt == 3'd4);

    // core registers
    logic [7:0]  sh;
    logic        smp;
    logic [3:0]  e;
    logic [10:0] cnt;
    logic        sck_r;
    logic [1:0]  tcnt;

    logic [10:0] halfm1;
    always_comb begin
        case (rate)
            4'd0:    halfm1 = 11'd0;
            4'd1:    halfm1 = 11'd1;
            4'd2:    halfm1 = 11'd3;
            4'd3:    halfm1 = 11'd15;
            4'd4:    halfm1 = 11'd31;
            4'd5:    halfm1 = 11'd7;
            4'd6:    halfm1 = 11'd63;
            4'd7:    halfm1 = 11'd127;
            4'd8:    halfm1 = 11'd255;
            4'd9:    halfm1 = 11'd511;
            4'd10:   halfm1 = 11'd1023;
            4'd11:   halfm1 = 11'd2047;
            default: halfm1 = 11'd2047;
        endcase
    end

    logic access;
    assign access = cyc_i & stb_i & ~ack_o;

    logic wr_push, wr_coll, rd_pop, start, rf_push;
    assign wr_push = access & we_i & (adr_i == 2'd2) & spe & ~wf_full;
    assign wr_coll = access & we_i & (adr_i == 2'd2) & spe & wf_full;
    assign rd_pop  = access & ~we_i & (adr_i == 2'd2) & spe & ~rf_empty;
    assign start   = spe & (state == S_IDLE) & ~wf_empty;
    assign rf_push = spe & (state == S_FIN) & ~rf_full;

    logic [7:0] rx_byte;
    assign rx_byte = cpha ? {sh[6:0], smp} : sh;

    logic [7:0] spsr_rd;
    assign spsr_rd = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};

    assign mosi_o = sh[7];
    assign sck_o  = spe & sck_r;
    assign inta_o = spif & spie;

    // memories (no reset)
    always_ff @(posedge clk_i) begin
        if (wr_push) wmem[wwp] <= dat_i;
        if (rf_push) rmem[rwp] <= rx_byte;
    end

    logic tick;
    assign tick = (state == S_RUN) && (cnt == 11'd0);

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr  <= 8'h10;
            sper  <= 8'h00;
            spif  <= 1'b0;
            wcol  <= 1'b0;
            ack_o <= 1'b0;
            dat_o <= 8'h00;
            wwp   <= 2'd0;
            wrp   <= 2'd0;
            rwp   <= 2'd0;
            rrp   <= 2'd0;
            wcnt  <= 3'd0;
            rcnt  <= 3'd0;
            state <= S_IDLE;
            sh    <= 8'h00;
            smp   <= 1'b0;
            e     <= 4'd0;
            cnt   <= 11'd0;
            sck_r <= 1'b0;
            tcnt  <= 2'd0;
        end else begin
            ack_o <= access;

            // bus register accesses
            if (access) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr <= dat_i | 8'h10;
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        2'd3: sper <= dat_i;
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        2'd0: dat_o <= spcr | 8'h10;
                        2'd1: dat_o <= spsr_rd;
                        2'd2: dat_o <= rmem[rrp];
                        2'd3: dat_o <= sper;
                    endcase
                end
            end

            if (wr_coll) wcol <= 1'b1;

            // FIFO bookkeeping
            if (wr_push) wwp <= wwp + 2'd1;
            if (start)   wrp <= wrp + 2'd1;
            wcnt <= wcnt + {2'b00, wr_push} - {2'b00, start};

            if (rf_push) rwp <= rwp + 2'd1;
            if (rd_pop)  rrp <= rrp + 2'd1;
            rcnt <= rcnt + {2'b00, rf_push} - {2'b00, rd_pop};

            // core
            case (state)
                S_IDLE: begin
                    sck_r <= cpol;
                    if (start) begin
                        sh    <= wmem[wrp];
                        cnt   <= halfm1;
                        e     <= 4'd0;
                        state <= S_RUN;
                    end
                end
                S_RUN: begin
                    if (cnt == 11'd0) begin
                        cnt   <= halfm1;
                        sck_r <= ~sck_r;
                        e     <= e + 4'd1;
                        if (!cpha) begin
                            if (!e[0]) smp <= miso_i;
                            else       sh  <= {sh[6:0], smp};
                        end else begin
                            if (e[0])          smp <= miso_i;
                            else if (e != 4'd0) sh <= {sh[6:0], smp};
                        end
                        if (e == 4'd15) state <= S_FIN;
                    end else begin
                        cnt <= cnt - 11'd1;
                    end
                end
                S_FIN: begin
                    sck_r <= cpol;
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

            // disabled core
            if (!spe) begin
                state <= S_IDLE;
                sck_r <= 1'b0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                tcnt  <= 2'd0;
                wwp   <= 2'd0;
                wrp   <= 2'd0;
                rwp   <= 2'd0;
                rrp   <= 2'd0;
                wcnt  <= 3'd0;
                rcnt  <= 3'd0;
            end
        end
    end

endmodule
