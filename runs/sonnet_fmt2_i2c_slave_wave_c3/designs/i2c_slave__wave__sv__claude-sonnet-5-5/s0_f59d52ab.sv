module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [2:0] {
        S_IDLE,
        S_RX,
        S_ACKPRE,
        S_ACK,
        S_TX,
        S_TXEND,
        S_MACK,
        S_MACKW
    } state_t;

    typedef enum logic [1:0] {
        K_ADDR,
        K_PTR,
        K_DATA
    } kind_t;

    state_t st;
    kind_t  kind;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_fd, sda_fd;
    logic [2:0] scl_cnt, sda_cnt;

    logic [7:0] sh;
    logic [7:0] tx_sh;
    logic [3:0] cnt;
    logic [7:0] ptr;
    logic       rd_mode;

    logic [7:0] byte_w;
    logic [7:0] rdval;
    logic       ev_start, ev_stop, ev_rise, ev_fall;

    assign byte_w   = {sh[6:0], sda_f};
    assign ev_start = sda_fd & ~sda_f & scl_f & scl_fd;
    assign ev_stop  = ~sda_fd & sda_f & scl_f & scl_fd;
    assign ev_rise  = scl_f & ~scl_fd;
    assign ev_fall  = ~scl_f & scl_fd;

    always_comb begin
        case (ptr)
            8'd0:    rdval = reg0_o;
            8'd1:    rdval = reg1_o;
            8'd2:    rdval = reg2_o;
            8'd3:    rdval = reg3_o;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_fd  <= 1'b1;
            sda_fd  <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
            st      <= S_IDLE;
            kind    <= K_ADDR;
            sh      <= 8'h00;
            tx_sh   <= 8'h00;
            cnt     <= 4'd0;
            ptr     <= 8'h00;
            rd_mode <= 1'b0;
            sda_o   <= 1'b1;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
        end else begin
            // synchronizers
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;

            // glitch filters: change after 5 consecutive differing samples
            if (scl_s2 == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s2;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            if (sda_s2 == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_s2;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end

            scl_fd <= scl_f;
            sda_fd <= sda_f;

            if (ev_start) begin
                st      <= S_RX;
                cnt     <= 4'd0;
                kind    <= K_ADDR;
                rd_mode <= 1'b0;
                sda_o   <= 1'b1;
            end else if (ev_stop) begin
                st    <= S_IDLE;
                sda_o <= 1'b1;
            end else if (ev_rise) begin
                case (st)
                    S_RX: begin
                        sh  <= byte_w;
                        cnt <= cnt + 4'd1;
                        if (cnt == 4'd7) begin
                            cnt <= 4'd0;
                            case (kind)
                                K_ADDR: begin
                                    if (byte_w[7:1] == 7'h3C) begin
                                        rd_mode <= byte_w[0];
                                        kind    <= K_PTR;
                                        st      <= S_ACKPRE;
                                    end else begin
                                        st <= S_IDLE;
                                    end
                                end
                                K_PTR: begin
                                    ptr  <= byte_w;
                                    kind <= K_DATA;
                                    st   <= S_ACKPRE;
                                end
                                default: begin
                                    case (ptr)
                                        8'd0:    reg0_o <= byte_w;
                                        8'd1:    reg1_o <= byte_w;
                                        8'd2:    reg2_o <= byte_w;
                                        8'd3:    reg3_o <= byte_w;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                    st  <= S_ACKPRE;
                                end
                            endcase
                        end
                    end
                    S_TX: begin
                        cnt <= cnt + 4'd1;
                        if (cnt == 4'd7) begin
                            cnt <= 4'd0;
                            ptr <= ptr + 8'd1;
                            st  <= S_TXEND;
                        end
                    end
                    S_MACK: begin
                        if (!sda_f) st <= S_MACKW;
                        else        st <= S_IDLE;
                    end
                    default: ;
                endcase
            end else if (ev_fall) begin
                case (st)
                    S_ACKPRE: begin
                        sda_o <= 1'b0;
                        st    <= S_ACK;
                    end
                    S_ACK: begin
                        sda_o <= 1'b1;
                        cnt   <= 4'd0;
                        if (rd_mode) begin
                            tx_sh <= rdval;
                            sda_o <= rdval[7];
                            st    <= S_TX;
                        end else begin
                            st <= S_RX;
                        end
                    end
                    S_TX: begin
                        tx_sh <= {tx_sh[6:0], 1'b0};
                        sda_o <= tx_sh[6];
                    end
                    S_TXEND: begin
                        sda_o <= 1'b1;
                        st    <= S_MACK;
                    end
                    S_MACKW: begin
                        tx_sh <= rdval;
                        sda_o <= rdval[7];
                        cnt   <= 4'd0;
                        st    <= S_TX;
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
